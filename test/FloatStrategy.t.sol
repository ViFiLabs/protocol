// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ForkFixture} from "./ForkFixture.sol";
import {Addresses} from "src/utils/Addresses.sol";
import {MetaVifi} from "src/core/MetaVifi.sol";
import {MetaVifiFloatStrategy} from "src/vault/MetaVifiFloatStrategy.sol";
import {ChainlinkRateSource} from "src/oracle/ChainlinkRateSource.sol";
import {ViFiFactory} from "src/core/ViFiFactory.sol";
import {SSAMMHook} from "src/hooks/SSAMMHook.sol";
import {GenesisMath} from "src/math/GenesisMath.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {Hooks} from "v4-core/src/libraries/Hooks.sol";
import {HookMiner} from "v4-periphery/test/shared/HookMiner.sol";
import {IStrategy} from "@yearn/interfaces/IStrategy.sol";

contract FloatStrategyTest is ForkFixture {
    MetaVifi internal metaVifi;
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

    // zeta, the buffer fraction, and A^ss. Registration-fixed at construction; restated
    // here rather than read off the factory.
    uint256 internal constant BUFFER = 0.5e18;
    uint256 internal constant SSAMM_A = 1_000;

    function setUp() public override {
        super.setUp();
        rateSource = address(new ChainlinkRateSource(Addresses.NGN_USD_FEED, ORACLE_MAX_AGE));
        metaVifi = _deployGovernedCore(RR_MAX);
        impl = new MetaVifiFloatStrategy(metaVifi);
        strategy = IStrategy(address(impl));
        // putFloat/drawFloat are onlyFloatStrategy, so without this bind every test below
        // reverts NotFloatStrategy and the adversarial test proves nothing.
        metaVifi.setFloatStrategy(address(impl));
        factory = _deployFactory(metaVifi);
        metaVifi.setFactory(address(factory));
        _deployKeeper(metaVifi, factory);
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

    /// @dev Constructs one registry currency out of the float. `provision` is USDC 6 dp;
    /// `(1-zeta)` of it is the draw `registerCurrency` takes.
    /// @dev One mined hook per currency: `BaseCustomCurve` binds a single `PoolKey`, so a
    /// second currency cannot reuse the first's. `hook` keeps the most recent.
    function _createCurrency(string memory code, uint256 provision) internal returns (bytes32) {
        hook = _deployHookFor(SSAMM_A);
        return keeper.createCurrency(
            ViFiFactory.CurrencyParams({
                code: code,
                rwaFiat: Addresses.CNGN,
                rateSource: rateSource,
                issuer: issuer,
                provision: provision,
                premium: PREMIUM,
                buffer: BUFFER,
                gamma: GAMMA,
                thetaMin: THETA_MIN,
                alphaBps: ALPHA_BPS,
                ssammA: SSAMM_A,
                ssammFee: 0,
                ssammHook: address(hook),
                varqHook: address(_deployVarqHookFor()),
                vpammFee: VPAMM_FEE,
                vpammTickSpacing: VPAMM_TICK_SPACING
            })
        );
    }

    /// @dev `V_F` on a registry currency's fiat, USDC 6 dp — core-maths section 3
    /// Definition 4's mark, the same one `navLP(id)` prices the position's FT leg with.
    /// The FORMULA is written out here rather than called on the core: `MetaVifi` exposes no
    /// id-taking `vF`, and a test that asked the contract for the formula it is checking would
    /// agree with it however wrong it was. The independence is partial and worth stating: `D`
    /// itself still comes from `_dMark(metaVifi, id)` below, so this helper checks the shape of the
    /// mark, not the denominator. `dMark`'s own correctness is pinned separately against
    /// reconstructed genesis numbers, which is what stops the two agreeing vacuously.
    function _markFiat(bytes32 id, uint256 fiat) internal view returns (uint256) {
        return Math.mulDiv(fiat, 1e18, _dMark(metaVifi, id)) / 1e12;
    }

    /// @dev `V_F(W_F)`, USDC 6 dp: the Issuer's genesis leg, value that genuinely leaves
    /// the protocol at a construction. Reconstructed from the registered parameters and
    /// the FROZEN `genesisOr` the registry recorded, not a live re-read -- the same input
    /// `createCurrency` used.
    function _issuerLeg(bytes32 id) internal view returns (uint256) {
        MetaVifi.Currency memory c = metaVifi.currency(id);
        GenesisMath.Genesis memory g = GenesisMath.construct(c.provision * 1e12, c.genesisOr, c.premium, c.buffer);
        return _markFiat(id, g.wF);
    }

    /// @dev The blocker this suite had to clear, asserted rather than assumed: BaseStrategy
    /// holds no logic of its own, so if the singleton were absent every one of these calls
    /// would return empty returndata instead of reverting. `asset()` and `management()` are
    /// storage the singleton's `initialize` wrote under delegatecall during the strategy's
    /// constructor, so reading them back proves initialisation ran.
    /// @dev THIS IS THE PIN ON THE SUBMODULE, and the reason it reads the constant off the
    /// DEPLOYED strategy rather than off `Addresses`. `tokenizedStrategyAddress` is a
    /// `constant`, so it is baked into `MetaVifiFloatStrategy`'s runtime bytecode at compile
    /// time out of whatever revision of Yearn's `BaseStrategy` the submodule happens to be
    /// checked out at — it cannot be overridden, injected or configured after the fact.
    /// Yearn's master branch carries a Foundry TEST placeholder there
    /// (`0x2e234DAe75C793f67A35089C9d99245E1C58470b`, which holds no code on Base) and each
    /// 3.1.x tag carries a DIFFERENT singleton, so a submodule bumped off the v3.0.4 tag
    /// silently changes what this contract delegatecalls. Nothing else in the repo would
    /// notice: this equality is the tripwire. If it fails, re-pin `lib/tokenized-strategy` to
    /// `v3.0.4` — do not edit the constant, and do not weaken this to match the submodule.
    /// @dev No `vm.etch` anywhere: `impl` reaches the singleton Yearn really deployed on
    /// Base, at `Addresses.FORK_BLOCK`, so what these tests drive is what a deployment drives.
    function test_strategy_delegatesToALiveTokenizedStrategySingleton() public view {
        assertEq(
            impl.tokenizedStrategyAddress(),
            Addresses.YEARN_TOKENIZED_STRATEGY,
            "the submodule is off the v3.0.4 tag: BaseStrategy delegatecalls the wrong singleton"
        );
        assertGt(impl.tokenizedStrategyAddress().code.length, 0, "the singleton is really deployed on this fork");
        assertEq(strategy.apiVersion(), "3.0.4", "the singleton answers, so the delegatecall lands on real code");
        assertEq(strategy.asset(), Addresses.USDC, "initialize() ran and recorded the asset");
        assertEq(strategy.management(), address(this), "initialize() ran and recorded the deployer as management");
    }

    /// @dev A deposit is a `putFloat`. Checks all three sides — the LP's money left, the
    /// core custodies it, and A_U booked it — because a strategy that took the deposit and
    /// sat on it would still mint the right shares and pass a shares-only assertion.
    function test_deposit_putsTheMoneyIntoTheFloat() public {
        _deposit(100_000e6);

        assertEq(metaVifi.aU(), 100_000e6, "the float booked the deposit");
        assertEq(IERC20(Addresses.USDC).balanceOf(address(metaVifi)), 100_000e6, "the core custodies the USDC");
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

        assertEq(metaVifi.aU(), 0, "the draw emptied the float");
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
        _createCurrency("NGN", 80_000e6); // zeta = 0.5: 40k to escrow, 40k to the hub, 80k committed

        assertEq(metaVifi.aU(), 20_000e6, "the commitment left the float");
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
        _createCurrency("NGN", 80_000e6); // zeta = 0.5: 40k to escrow, 40k to the hub, 80k committed

        vm.prank(lp);
        strategy.withdraw(20_000e6, lp, lp);

        assertEq(metaVifi.aU(), 0, "the draw took the float down to the committed floor");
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
        _createCurrency("NGN", 80_000e6); // zeta = 0.5: 40k to escrow, 40k to the hub, 80k committed
        fundUSDC(address(strategy), 5_000e6); // an airdrop, outside the metaVifi's books

        // maxWithdraw is min(the LP's 100k claim, the ceiling), so serving 25k is already a
        // statement that the hook returned 25k — asserting the hook directly as well adds
        // nothing that can fail on its own.
        assertEq(strategy.maxWithdraw(lp), 25_000e6, "the singleton serves the float plus the loose balance");

        vm.prank(lp);
        strategy.withdraw(25_000e6, lp, lp);

        assertEq(IERC20(Addresses.USDC).balanceOf(lp), 25_000e6, "the LP received both parts");
        assertEq(metaVifi.aU(), 0, "the core was asked only for the 20k it could give");
        assertEq(IERC20(Addresses.USDC).balanceOf(address(strategy)), 0, "the loose balance went out first");
    }

    /// @dev The report is `navL()`, whatever `navL()` says. A construction is NOT
    /// value-conserving against the float the way `seedVpamm` was: Definition 10 hands
    /// `W_F` to the Issuer, and that leg is canon's `NAV_U` -- a liability to whoever holds
    /// the currency, not vault equity -- so `navL()` does not count it and it shows up here
    /// as reported loss.
    ///
    /// So the assertion is not "no loss" but "the loss is exactly `V_F(W_F)`, and not one
    /// unit more" -- which fails against a report marked on `A_U` alone (that would book
    /// the whole 80k), against a mark that dropped the position, and against a `navL()`
    /// that had gone on treating the parked `Z_F` as somebody else's (that would book
    /// 36,190.476191 instead of 8,000.000001 -- re-measured when the airlock split halved
    /// this fixture's provision to keep `A_U` at the 20,000 the suite is written against).
    function test_report_marksTheStrategyAtCoreNav() public {
        _deposit(100_000e6);
        bytes32 id = _createCurrency("NGN", 80_000e6); // zeta = 0.5, so the whole 80k is committed

        (uint256 profit, uint256 loss) = strategy.report();

        emit log_named_uint("navL() after the construction", metaVifi.navL());
        emit log_named_uint("reported loss", loss);
        emit log_named_uint("V_F(W_F), value that really left", _issuerLeg(id));

        assertEq(profit, 0, "a construction is not a profit");
        assertEq(strategy.totalAssets(), metaVifi.navL(), "the strategy is marked at the core's NAV");
        // Floors to 6 dp on both sides, so 2 units is the exact cost of the integer
        // arithmetic and not a slack tolerance.
        assertApproxEqAbs(loss, _issuerLeg(id), 2, "the loss is exactly the value navL() stops counting");
        // And the magnitude, independently: V_F(W_F) = iota*Delta^gen_U*(O_R+I_R)/(P_R+rho),
        // and at genesis P_R = O_R and rho = I_R, so the rate cancels and the Issuer's leg
        // is a tenth of the provision in dollars. Without this line a loss of zero against
        // an issuerLeg that computed to zero would agree with itself.
        assertApproxEqAbs(_issuerLeg(id), 8_000e6, 1, "iota * Delta^gen_U really left for the Issuer");
    }

    /// @dev The report's second term. Asset sitting loose on the strategy is real and
    /// outside the core's books, so a report that marked only `navL()` would under-mark the
    /// strategy by exactly whatever was donated or left undeployed -- and the next
    /// withdrawal would realise it as phantom profit for whoever happened to be present.
    /// @dev A construction still dominates the report (see the test above: the Issuer's leg
    /// is 16k), so the loose balance shows up as 5k LESS loss rather than as 5k of
    /// profit. That is the same claim measured from the other side, and it still fails
    /// against a `_harvestAndReport` that dropped the `asset.balanceOf(this)` term: the
    /// loss would then be 5k larger.
    function test_report_booksLooseAssetOnTopOfTheNav() public {
        _deposit(100_000e6);
        bytes32 id = _createCurrency("NGN", 80_000e6); // zeta = 0.5, so the whole 80k is committed
        fundUSDC(address(strategy), 5_000e6); // an airdrop, outside the metaVifi's books

        (uint256 profit, uint256 loss) = strategy.report();

        assertEq(profit, 0, "the construction still dominates, so there is no profit to book");
        assertEq(strategy.totalAssets(), metaVifi.navL() + 5_000e6, "NAV plus what is idle here");
        assertApproxEqAbs(
            loss + 5_000e6, _issuerLeg(id), 2, "the loose balance is booked: it shrinks the loss by its own size"
        );
    }

    /// @dev Create-then-report over TWO currencies at once, driven through the strategy
    /// layer rather than read directly off the core. `navL()`'s additivity over the
    /// registry is proved directly in `Factory.t.sol`'s `test_navL_sumsEveryRegisteredCurrency`;
    /// this is the same claim through `_harvestAndReport`, which is what Yearn's allocator
    /// actually calls, plus the exact conservation identity for the SECOND currency -- which
    /// is what proves the first construction did not silently absorb or duplicate the
    /// second's draw.
    ///
    /// Genesis converts each `X_R` of float into three claims and `navL()` books two of
    /// them: `X_R = NAV_LP(id) + V_F(Z_F) + V_F(W_F)`, the marked position, the `Z_F` fiat
    /// parked on the core, and the `W_F` handed to the Issuer. Only the last is outside the
    /// L-book -- it is core-maths' `NAV_U`, owed to whoever holds the currency -- so the
    /// loss over two constructions is the two Issuer legs and nothing else.
    function test_report_booksEveryRegisteredCurrency() public {
        _deposit(100_000e6);
        bytes32 first = _createCurrency("NGN", 20_000e6);
        bytes32 second = _createCurrency("NGN2", 40_000e6);
        MetaVifi.Currency memory c1 = metaVifi.currency(first);
        MetaVifi.Currency memory c2 = metaVifi.currency(second);

        // The premise the sum rests on, stated rather than assumed: two disjoint pools
        // over disjoint FT/RT pairs, so adding their marks cannot double-count.
        // `registerCurrency` refuses a `vpammKey` naming any pair but the entry's own.
        assertTrue(address(c1.ft) != address(c2.ft), "two disjoint currencies, two disjoint FTs");

        GenesisMath.Genesis memory g2 = GenesisMath.construct(40_000e6 * 1e12, c2.genesisOr, PREMIUM, BUFFER);
        uint256 expectedMark2 = Math.mulDiv(2 * g2.yF, 1e18, c2.genesisOr + PREMIUM) / 1e12;
        assertApproxEqAbs(metaVifi.navLP(second), expectedMark2, 1, "the second position is marked at 2*Y_F/FMR");

        uint256 unbooked = _issuerLeg(first) + _issuerLeg(second);
        // Unequal, by construction: the two provisions differ, so the sum below cannot be
        // satisfied by doubling either term.
        assertTrue(_issuerLeg(first) != _issuerLeg(second), "two unequal legs, so neither stands in for the sum");
        (uint256 profit, uint256 loss) = strategy.report();

        assertEq(profit, 0, "two constructions are not a profit");
        assertApproxEqAbs(loss, unbooked, 4, "the loss is the unbooked fiat of BOTH currencies, never either position");
        assertEq(
            strategy.totalAssets(), metaVifi.navL(), "the strategy is marked at the core's whole NAV, summed over both"
        );
    }
}
