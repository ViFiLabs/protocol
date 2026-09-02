// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ForkFixture} from "./ForkFixture.sol";
import {Addresses} from "src/Addresses.sol";
import {Core} from "src/Core.sol";
import {CoreFloatStrategy} from "src/CoreFloatStrategy.sol";
import {ChainlinkRateSource} from "src/ChainlinkRateSource.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IStrategy} from "@yearn/interfaces/IStrategy.sol";
import {TokenizedStrategy} from "@yearn/TokenizedStrategy.sol";

contract FloatStrategyTest is ForkFixture {
    Core internal core;
    CoreFloatStrategy internal impl;
    /// @dev The vault-facing surface. Everything a Yearn allocator drives — deposit,
    /// withdraw, maxWithdraw, report — lives on the TokenizedStrategy singleton and reaches
    /// the strategy through its fallback, so it is not on `CoreFloatStrategy`'s own ABI.
    IStrategy internal strategy;

    /// @dev Yearn's BaseStrategy delegatecalls this hardcoded singleton, and on Base the
    /// address holds no code. A delegatecall to a codeless address SUCCEEDS with empty
    /// returndata, so an unpatched BaseStrategy would construct without initialising and
    /// then answer nothing — no revert anywhere to say so. Stand the real implementation
    /// up there before anything else.
    address internal constant TOKENIZED_STRATEGY = 0x2e234DAe75C793f67A35089C9d99245E1C58470b;

    // The vpAMM's genesis parameters, the same pair GenesisTest opens the pool with.
    uint24 internal constant VPAMM_FEE = 0;
    int24 internal constant VPAMM_TICK_SPACING = 60;

    function setUp() public override {
        super.setUp();
        _standUpTokenizedStrategy();
        core = new Core(
            Addresses.USDC,
            Addresses.CNGN,
            address(new ChainlinkRateSource(Addresses.NGN_USD_FEED)),
            Addresses.CURVE_NG_FACTORY,
            Addresses.POOL_MANAGER
        );
        impl = new CoreFloatStrategy(core);
        strategy = IStrategy(address(impl));
        // putFloat/drawFloat are onlyFloatStrategy, so without this bind every test below
        // reverts NotFloatStrategy and the adversarial test proves nothing.
        core.setFloatStrategy(address(impl));
    }

    /// @dev `FACTORY` is immutable, so the real v3.0.4 factory is baked into the runtime
    /// code and survives the etch; the constructor's `asset = address(1)` write is a
    /// direct-initialisation guard on the deployed copy's own storage, which delegatecall
    /// never reads.
    function _standUpTokenizedStrategy() internal {
        // Fires on either of two causes: the fork does have code there after all (Yearn
        // deployed a real singleton on Base), or an earlier `new` in this setUp has landed
        // on the slot — see the nonce note below. Etching over either would be silent.
        assertEq(TOKENIZED_STRATEGY.code.length, 0, "nothing else may occupy the etch target before the etch");
        address singleton = address(new TokenizedStrategy(Addresses.YEARN_FACTORY));
        vm.etch(TOKENIZED_STRATEGY, singleton.code);
        // The constant is a CREATE address of this very contract — Yearn picked the
        // deterministic nonce-2 slot of a Foundry test contract — so without this step a
        // later `new` here would try to deploy on top of the singleton and fail.
        uint64 nonce = vm.getNonce(address(this));
        if (vm.computeCreateAddress(address(this), nonce) == TOKENIZED_STRATEGY) {
            vm.setNonce(address(this), nonce + 1);
        }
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
    /// `Core.DrawExceedsMax`: `withdraw` checks `assets <= _maxWithdraw(owner)` before it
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
}
