// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {TokenizedStrategyBootstrap} from "./TokenizedStrategyBootstrap.sol";
import {Addresses} from "src/Addresses.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {MetaVifiFloatStrategy} from "src/MetaVifiFloatStrategy.sol";
import {ChainlinkRateSource} from "src/ChainlinkRateSource.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {SSAMMHook} from "src/SSAMMHook.sol";
import {GenesisMath} from "src/GenesisMath.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {Hooks} from "v4-core/src/libraries/Hooks.sol";
import {HookMiner} from "v4-periphery/test/shared/HookMiner.sol";
import {IStrategy} from "@yearn/interfaces/IStrategy.sol";

contract FloatStrategyTest is TokenizedStrategyBootstrap {
    MetaVifi internal core;
    MetaVifiFloatStrategy internal impl;
    /// @dev The vault-facing surface. Everything a Yearn allocator drives — deposit,
    /// withdraw, maxWithdraw, report — lives on the TokenizedStrategy singleton and reaches
    /// the strategy through its fallback, so it is not on `MetaVifiFloatStrategy`'s own ABI.
    IStrategy internal strategy;

    /// @dev The construction path, stood up alongside the strategy so one suite can drive
    /// create-then-report. Both are needed: `createCurrency` opens the ssAMM through the
    /// hook, which is factory-gated.
    ViFiFactory internal factory;
    SSAMMHook internal hook;
    address internal rateSource;

    // The vpAMM's genesis parameters, the same pair GenesisTest opens the pool with.
    uint24 internal constant VPAMM_FEE = 0;
    int24 internal constant VPAMM_TICK_SPACING = 60;

    // I_R, WAD. Derived off-chain from the pinned feed's RAW answer exactly as
    // `Factory.t.sol` derives it: NGN/USD latestRoundData().answer = 75018 at 8 dp, so
    // O_R = 1e26 / 75018 = 1333013410114905755951 and I_R = O_R / 20.
    uint256 internal constant PREMIUM = 66650670505745287797;

    // zeta, the buffer fraction, and A^ss. Registration-fixed per DESIGN-createCurrency.md
    // D17; restated here rather than read off the factory.
    uint256 internal constant BUFFER = 0.5e18;
    uint256 internal constant SSAMM_A = 100;

    function setUp() public override {
        super.setUp();
        _standUpTokenizedStrategy();
        rateSource = address(new ChainlinkRateSource(Addresses.NGN_USD_FEED));
        core = new MetaVifi(Addresses.USDC, Addresses.CNGN, rateSource, Addresses.POOL_MANAGER);
        impl = new MetaVifiFloatStrategy(core);
        strategy = IStrategy(address(impl));
        // putFloat/drawFloat are onlyFloatStrategy, so without this bind every test below
        // reverts NotFloatStrategy and the adversarial test proves nothing.
        core.setFloatStrategy(address(impl));
        // Deployed AFTER the strategy, deliberately: `_standUpTokenizedStrategy` etches onto
        // this contract's own nonce-2 CREATE slot, and every deployment above is positioned
        // against that. Appending here leaves `core`, its FT/RT and `impl` at the addresses
        // the rest of this suite was measured at.
        hook = _deployHook();
        factory = new ViFiFactory(core, hook);
        core.setFactory(address(factory));
        hook.setFactory(address(factory));
    }

    /// @dev Deposits `amount` of LP money through the vault surface, which is the only
    /// route into the float now that the strategy is the bound caller.
    function _deposit(uint256 amount) internal {
        fundUSDC(lp, amount);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(strategy), amount);
        strategy.deposit(amount, lp);
        vm.stopPrank();
    }

    /// @dev Opens the vpAMM and commits `amount` of the float to it.
    function _commit(uint256 amount) internal {
        core.openVpammPool(VPAMM_FEE, VPAMM_TICK_SPACING);
        core.seedVpamm(amount);
    }

    /// @dev Constructs one registry currency out of the float. `provision` is USDC 6 dp;
    /// `(1-zeta)` of it is the draw `registerCurrency` takes.
    function _createCurrency(string memory symbol, uint256 provision) internal returns (bytes32) {
        return factory.createCurrency(
            ViFiFactory.CurrencyParams({
                name: "ViFi NGN",
                symbol: symbol,
                rwaFiat: Addresses.CNGN,
                rateSource: rateSource,
                issuer: issuer,
                provision: provision,
                premium: PREMIUM,
                buffer: BUFFER,
                ssammA: SSAMM_A,
                ssammFee: 0,
                vpammFee: VPAMM_FEE,
                vpammTickSpacing: VPAMM_TICK_SPACING
            })
        );
    }

    /// @dev The hook's permissions are the bottom 14 bits of its address, so it can only be
    /// deployed at a mined CREATE2 salt (D28) — the same routine `Factory.t.sol` uses. The
    /// constructor args passed to the miner MUST be the ones deployed with.
    function _deployHook() internal returns (SSAMMHook fresh) {
        bytes memory args = abi.encode(Addresses.POOL_MANAGER, address(this));
        (address mined, bytes32 salt) = HookMiner.find(address(this), _flags(), type(SSAMMHook).creationCode, args);
        fresh = new SSAMMHook{salt: salt}(IPoolManager(Addresses.POOL_MANAGER), address(this));
        assertEq(address(fresh), mined, "the hook deployed at the mined salt");
    }

    function _flags() internal pure returns (uint160) {
        return uint160(Hooks.BEFORE_ADD_LIQUIDITY_FLAG | Hooks.BEFORE_SWAP_FLAG | Hooks.BEFORE_SWAP_RETURNS_DELTA_FLAG);
    }

    /// @dev `V_F` on a registry currency's fiat, USDC 6 dp — core-maths section 3
    /// Definition 4's mark, the same one `navLP(id)` prices the position's FT leg with.
    /// The FORMULA is written out here rather than called on the core: `MetaVifi` exposes no
    /// id-taking `vF`, and a test that asked the contract for the formula it is checking would
    /// agree with it however wrong it was. The independence is partial and worth stating: `D`
    /// itself still comes from `core.dMark(id)` below, so this helper checks the shape of the
    /// mark, not the denominator. `dMark`'s own correctness is pinned separately against
    /// reconstructed genesis numbers, which is what stops the two agreeing vacuously.
    function _markFiat(bytes32 id, uint256 fiat) internal view returns (uint256) {
        return Math.mulDiv(fiat, 1e18, core.dMark(id)) / 1e12;
    }

    /// @dev The blocker this task had to clear, asserted rather than assumed: BaseStrategy
    /// holds no logic of its own, so if the singleton were absent every one of these calls
    /// would return empty returndata instead of reverting. `asset()` and `management()` are
    /// storage the singleton's `initialize` wrote under delegatecall during the strategy's
    /// constructor, so reading them back proves the etch took and that initialisation ran.
    function test_strategy_delegatesToALiveTokenizedStrategySingleton() public view {
        assertGt(impl.tokenizedStrategyAddress().code.length, 0, "the etch landed on the slot BaseStrategy calls");
        assertEq(strategy.apiVersion(), "3.1.0", "the singleton answers, so the delegatecall lands on real code");
        assertEq(strategy.asset(), Addresses.USDC, "initialize() ran and recorded the asset");
        assertEq(strategy.management(), address(this), "initialize() ran and recorded the deployer as management");
    }

    /// @dev A deposit is a `putFloat`. Checks all three sides — the LP's money left, the
    /// core custodies it, and A_U booked it — because a strategy that took the deposit and
    /// sat on it would still mint the right shares and pass a shares-only assertion.
    function test_deposit_putsTheMoneyIntoTheFloat() public {
        _deposit(100_000e6);

        assertEq(core.aU(), 100_000e6, "the float booked the deposit");
        assertEq(IERC20(Addresses.USDC).balanceOf(address(core)), 100_000e6, "the core custodies the USDC");
        assertEq(IERC20(Addresses.USDC).balanceOf(address(strategy)), 0, "nothing was left idle on the strategy");
        assertEq(strategy.balanceOf(lp), 100_000e6, "shares minted 1:1 into an empty strategy");
    }

    /// @dev With nothing committed the ceiling must not bind at all: the whole float is
    /// withdrawable and the round trip returns every cent. This is the test that would fail
    /// against a ceiling that is merely conservative — one returning the loose balance, or
    /// zero — which the adversarial test alone would happily accept.
    function test_maxWithdraw_isTheWholeFloatBeforeAnythingIsCommitted() public {
        _deposit(100_000e6);

        assertEq(strategy.maxWithdraw(lp), 100_000e6, "an uncommitted float is withdrawable in full");

        vm.prank(lp);
        strategy.withdraw(100_000e6, lp, lp);

        assertEq(core.aU(), 0, "the draw emptied the float");
        assertEq(IERC20(Addresses.USDC).balanceOf(lp), 100_000e6, "the LP got the whole deposit back");
        assertEq(strategy.balanceOf(lp), 0, "and burned every share for it");
    }

    /// @dev The vault must not be able to pull float the core has committed. This is the
    /// test that proves renting the vault did not rent away solvency.
    /// @dev The refusal comes from the TokenizedStrategy singleton, NOT from
    /// `MetaVifi.DrawExceedsMax`: `withdraw` checks `assets <= _maxWithdraw(owner)` before it
    /// ever calls `freeFunds`, and `_maxWithdraw` is where `availableWithdrawLimit` is
    /// consulted. The core's own ceiling is the backstop behind it — delete
    /// `availableWithdrawLimit` and this same call reaches `drawFloat` and reverts
    /// `DrawExceedsMax(100000000000, 20000000000)` instead.
    function test_allocatorCannotDrawCommittedFloat() public {
        _deposit(100_000e6);
        _commit(80_000e6); // 80k now committed to a live position

        assertEq(core.aU(), 20_000e6, "the commitment left the float");
        assertEq(strategy.maxWithdraw(lp), 20_000e6, "only the uncommitted float is withdrawable");
        // The LP's claim is untouched — the shares are still worth the full deposit. The
        // ceiling makes that claim illiquid, it does not write it down.
        assertEq(strategy.convertToAssets(strategy.balanceOf(lp)), 100_000e6, "the LP's claim is still the full 100k");

        vm.expectRevert(bytes("ERC4626: withdraw more than max"));
        vm.prank(lp);
        strategy.withdraw(100_000e6, lp, lp);
    }

    /// @dev The boundary pair that pins the ceiling to exactly `maxDraw()`. A ceiling that
    /// merely errs low would pass the adversarial test above and fail the first half of
    /// this one; a ceiling that errs high would fail the second.
    function test_withdraw_clearsTheCeilingExactlyAndRefusesOneUnitAbove() public {
        _deposit(100_000e6);
        _commit(80_000e6);

        vm.prank(lp);
        strategy.withdraw(20_000e6, lp, lp);

        assertEq(core.aU(), 0, "the draw took the float down to the committed floor");
        assertEq(IERC20(Addresses.USDC).balanceOf(lp), 20_000e6, "the LP received the uncommitted float");
        assertEq(strategy.maxWithdraw(lp), 0, "and nothing further is withdrawable");

        vm.expectRevert(bytes("ERC4626: withdraw more than max"));
        vm.prank(lp);
        strategy.withdraw(1, lp, lp);
    }

    /// @dev The ceiling's second term. Asset sitting loose on the strategy is withdrawable
    /// without touching the core at all, so it adds to `maxDraw()` rather than being capped
    /// by it — and `_withdraw` spends the idle balance first, which is why the core is only
    /// asked for the remainder. Both terms are pinned by the amount the ceiling admits, not
    /// by which side refuses: `maxDraw()` alone caps this at 20k and the loose balance alone
    /// caps it at 5k, so either omission refuses the 25k withdrawal. Neither could overdraw
    /// the core even if it tried — `drawFloat` bounds that independently.
    function test_availableWithdrawLimit_addsLooseAssetToTheCeiling() public {
        _deposit(100_000e6);
        _commit(80_000e6);
        fundUSDC(address(strategy), 5_000e6); // an airdrop, outside the core's books

        // maxWithdraw is min(the LP's 100k claim, the ceiling), so serving 25k is already a
        // statement that the hook returned 25k — asserting the hook directly as well adds
        // nothing that can fail on its own.
        assertEq(strategy.maxWithdraw(lp), 25_000e6, "the singleton serves the float plus the loose balance");

        vm.prank(lp);
        strategy.withdraw(25_000e6, lp, lp);

        assertEq(IERC20(Addresses.USDC).balanceOf(lp), 25_000e6, "the LP received both parts");
        assertEq(core.aU(), 0, "the core was asked only for the 20k it could give");
        assertEq(IERC20(Addresses.USDC).balanceOf(address(strategy)), 0, "the loose balance went out first");
    }

    /// @dev A report after a commitment must not read as a loss. `seedVpamm` moves value
    /// from A_U into NAV_LP, so a report marked on A_U alone would book the whole 80k as a
    /// loss and burn the LP's shares for it; marking on `nav()` is what makes the
    /// deployment value-conserving. The residual single unit is `navLP()`'s documented
    /// downward rounding, not a real loss.
    function test_report_marksTheStrategyAtCoreNav() public {
        _deposit(100_000e6);
        _commit(80_000e6);

        (uint256 profit, uint256 loss) = strategy.report();

        assertEq(profit, 0, "a commitment is not a profit");
        assertLe(loss, 1, "nor a loss beyond navLP's one-unit rounding");
        assertEq(strategy.totalAssets(), core.nav(), "the strategy is marked at the core's NAV");
    }

    /// @dev The report's second term. Asset sitting loose on the strategy is real and
    /// outside the core's books, so a report that marked only `nav()` would under-mark the
    /// strategy by exactly whatever was donated or left undeployed — and the next
    /// withdrawal would realise it as phantom profit for whoever happened to be present.
    /// The assertion is on the returned `profit`, which is pre-fee: `performanceFee`
    /// defaults to 1000 bps, so a post-fee share balance would not pin the number.
    function test_report_booksLooseAssetOnTopOfTheNav() public {
        _deposit(100_000e6);
        _commit(80_000e6);
        fundUSDC(address(strategy), 5_000e6); // an airdrop, outside the core's books

        (uint256 profit, uint256 loss) = strategy.report();

        assertApproxEqAbs(profit, 5_000e6, 1, "the loose balance is booked, not ignored");
        assertEq(loss, 0, "and it is not a loss");
        assertEq(strategy.totalAssets(), core.nav() + 5_000e6, "NAV plus what is idle here");
    }

    /// @dev Create-then-report, the path no task owned. `registerCurrency` debits the float
    /// by `X_R` to fund a registry currency's vpAMM position, and until `nav()` summed that
    /// position the whole draw reached `_harvestAndReport` as a realised loss — Yearn burned
    /// the LP's shares for money the core still holds, in a position it still owns.
    ///
    /// BOTH books are live here on purpose. The legacy singleton `vpammKey` position and one
    /// registry currency's are disjoint pools over disjoint FT/RT pairs, and the fix is that
    /// `nav()` is ADDITIVE over the two; a sum that dropped either would pass a one-book
    /// test. Dropping the registry term is the defect this closes; dropping the singleton
    /// term is the shape of the earlier attempt that was reverted.
    ///
    /// What conservation actually holds is NOT `nav()` unchanged, and the difference is the
    /// point. Genesis converts `X_R` of float into three claims, and `nav()` books exactly
    /// one of them:
    ///
    ///     X_R  =  NAV_LP(id)  +  V_F(Z_F)  +  V_F(W_F)
    ///
    /// the marked position, the `Z_F` fiat parked on the core, and the `W_F` handed to the
    /// Issuer. The identity is exact rather than approximate: `NAV_LP(id) = 2*Y_F/D` and
    /// `V_F(Z_F) + V_F(W_F) = (F_0 - Y_F)/D`, which sum to `X_R*(O_R + I_R)/D = X_R` because
    /// `D` IS `O_R + I_R` at genesis. The last two terms are FIAT — core-held and
    /// Issuer-held — not positions, and `nav() = A_U + Sum NAV_LP` books neither by
    /// construction. That is D26's `navL()`/`navG()` split, M2c work.
    ///
    /// So the report still shows a loss, and this test says exactly how much: the two
    /// unbooked fiat claims and nothing else. Under the defect the loss is the whole `X_R`.
    function test_report_booksTheRegistryPositionAsWellAsTheSingleton() public {
        _deposit(100_000e6);
        _commit(20_000e6); // the legacy singleton book

        bytes32 id = _createCurrency("vNGN", 40_000e6);
        MetaVifi.Currency memory c = core.currency(id);
        GenesisMath.Genesis memory g = GenesisMath.construct(40_000e6 * 1e12, c.genesisOr, PREMIUM, BUFFER);
        uint256 draw = g.xR / 1e12; // (1-zeta) * provision, USDC 6 dp

        assertEq(core.aU(), 100_000e6 - 20_000e6 - draw, "the float paid for both books");
        // The premise the sum rests on, stated rather than assumed: the two books are
        // different pools over different pairs, so adding them cannot double-count.
        // `ViFiFactory` CREATEs a registry currency's FT and RT; the singleton's are
        // `MetaVifi`'s own constructor's, and `registerCurrency` refuses a `vpammKey`
        // naming any pair but the entry's own.
        assertTrue(address(c.ft) != address(core.ft()), "the registry currency has its own FT");
        assertTrue(address(c.rt) != address(core.rt()), "and its own RT");

        // NAV_LP(id) reconstructed from the genesis numbers and `FMR = O_R + I_R`, not read
        // back off `dMark(id)`: the core derives `D` from the token supplies and the pool's
        // own price, so a test that reused it would agree with it however wrong it was.
        uint256 expectedMark = Math.mulDiv(2 * g.yF, 1e18, c.genesisOr + PREMIUM) / 1e12;
        assertApproxEqAbs(core.navLP(id), expectedMark, 1, "the registry position is marked at 2*Y_F/FMR");
        assertApproxEqAbs(core.navLP(), 20_000e6, 1, "and the singleton position is still marked at its cost");

        // The conservation identity above, in the terms the core keeps its books. Measured
        // on this fixture: NAV_LP(id) 1904.761904 + V_F(Z_F) 14095.238095 + V_F(W_F)
        // 4000.000000 = 19999.999999 against a 20000.000000 draw, one 6-dp unit of floor
        // residue and it is on the protocol's side of the rounding.
        uint256 unbooked = _markFiat(id, g.zF) + _markFiat(id, g.wF);
        assertApproxEqAbs(core.navLP(id) + unbooked, draw, 1, "every dollar drawn is one of the three claims");
        assertLe(core.navLP(id) + unbooked, draw, "and the marks never invent value");
        assertEq(_markFiat(id, g.wF), 4_000e6, "V_F(W_F) is iota * provision, whatever the rates do");

        (uint256 profit, uint256 loss) = strategy.report();

        assertEq(profit, 0, "a genesis is not a profit");
        // Measured 18095.238097 against an unbooked 18095.238095: two 6-dp units, one from
        // `navLP()`'s documented downward rounding on the singleton book and one from
        // `navLP(id)`'s on the registry book. Under the defect this read 20000.000001 --
        // the whole draw, plus that same singleton unit.
        assertApproxEqAbs(loss, unbooked, 2, "the loss is the unbooked fiat, never the position");
        assertEq(strategy.totalAssets(), core.nav(), "the strategy is marked at the core's whole NAV");
    }
}
