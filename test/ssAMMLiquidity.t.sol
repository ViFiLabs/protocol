// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ForkFixture} from "./ForkFixture.sol";

import {TestSwapper} from "./TestSwapper.sol";

import {Addresses} from "script/helpers/Addresses.sol";

import {MetaVifi} from "src/MetaVifi.sol";

import {ssAMMHook, SSAMM_MINIMUM_LIQUIDITY, SSAMM_MIN_COMMITMENT_LOCK} from "src/hooks/ssAMMHook.sol";

import {ssAMMMath} from "src/math/ssAMMMath.sol";

import {ViFiFactory} from "src/ViFiFactory.sol";

import {VifiKeeper} from "src/VifiKeeper.sol";

import {BaseCustomAccounting} from "@uniswap-hooks/src/base/BaseCustomAccounting.sol";

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";

import {Currency as V4Currency} from "v4-core/src/types/Currency.sol";

import {DataTypes} from "src/utils/DataTypes.sol";

import {Test} from "@forge-std/Test.sol";

import {ssAMMSwapRouter} from "test/ssAMMHook.t.sol";

import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";

import {IHooks} from "v4-core/src/interfaces/IHooks.sol";

import {Hooks} from "v4-core/src/libraries/Hooks.sol";

import {CustomRevert} from "v4-core/src/libraries/CustomRevert.sol";

import {TickMath} from "v4-core/src/libraries/TickMath.sol";

import {PoolKey} from "v4-core/src/types/PoolKey.sol";

import {SwapParams} from "v4-core/src/types/PoolOperation.sol";
import {Errors} from "src/utils/Errors.sol";

/// @notice The Guarantor book's liquidity doors (D115-D118): VifiKeeper is the only way in, the
/// owner is the keeper's caller, the ssAMM hook never unlocks, and exit is canon's two steps,
/// cooldown then release after `tau` (`core-maths.md:514-515`). Plus the genesis seed (D116):
/// `createCurrency` seeds the book through the same add path, so `S_G > 0` from birth (`:534`).
/// @dev The currency charges a fee with a Guarantor share (`gamma = 1%`, `alpha = 50%`), so rent
/// really accrues and the cooldown's "rent stops at once" is a measured claim, not a vacuous one.
abstract contract ssAMMLiquidityFixture is ForkFixture {
    MetaVifi internal metaVifi;
    ViFiFactory internal factory;
    TestSwapper internal router;
    address internal rateSource;
    bytes32 internal id;

    address internal bob = makeAddr("bob");
    address internal alice = makeAddr("alice");

    uint256 internal constant GENESIS_FLOAT = 200_000e6;
    uint256 internal constant PROVISION = 100_000e6;
    // I_R is 5% of the fixture gate genesis rate, as in `Depth.t.sol`.
    uint256 internal constant PREMIUM = 66650670505745287797;
    uint256 internal constant SSAMM_A = 1_000;
    uint256 internal constant FEE_GAMMA = 1e16;
    uint256 internal constant FEE_ALPHA_BPS = 5_000;
    uint256 internal constant JOIN = 1_000e18;
    uint256 internal constant ROUTE_IN = 1_000e6;

    function setUp() public virtual override {
        super.setUp();
        rateSource = _gateFor("NGN");
        metaVifi = _deployGovernedCore(RR_MAX);
        metaVifi.setVault(lp);
        factory = _deployFactory(metaVifi);
        metaVifi.setFactory(address(factory));
        _deployKeeper(metaVifi, factory);
        router = new TestSwapper(Addresses.POOL_MANAGER, address(metaVifi));

        fundUSDC(lp, GENESIS_FLOAT);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(metaVifi), GENESIS_FLOAT);
        metaVifi.putFloat(GENESIS_FLOAT);
        vm.stopPrank();

        id = _admit(_params("NGN", _deployHookFor(SSAMM_A)));
    }

    function _params(string memory currencyName, ssAMMHook hook) internal returns (ViFiFactory.CurrencyParams memory) {
        return ViFiFactory.CurrencyParams({
            currencyName: currencyName,
            rwaFiat: Addresses.CNGN,
            rateSource: _rateSourceFor(currencyName, rateSource),
            issuer: issuer,
            provision: PROVISION / 4,
            premium: PREMIUM,
            buffer: 0.5e18,
            gamma: FEE_GAMMA,
            thetaMin: THETA_MIN,
            alphaBps: FEE_ALPHA_BPS,
            ssammA: SSAMM_A,
            ssammFee: 0,
            ssammHook: address(hook),
            varqHook: address(_deployVARQHookFor()),
            vpammFee: 0,
            vpammTickSpacing: 60
        });
    }

    function _ssamm(bytes32 ccy) internal view returns (ssAMMHook) {
        return ssAMMHook(address(metaVifi.currency(ccy).ssammKey.hooks));
    }

    function _terminate(bytes32 ccy) internal {
        metaVifi.cosignTermination(ccy);
        keeper.declareTermination(ccy);
        assertTrue(metaVifi.currency(ccy).terminated, "the currency closed");
    }
}

contract ssAMMLiquidityTest is ssAMMLiquidityFixture {
    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    The one way in (D115)                   */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The shares land on the keeper's caller. Neither the core, which paid the hook, nor the
    /// keeper, which opened the lock, holds a share.
    function test_addLiquidity_creditsTheCallerNotTheCore() public {
        uint256 shares = _join(bob, JOIN);
        ssAMMHook hook = _ssamm(id);
        assertGt(shares, 0, "not vacuous: the deposit minted shares");
        assertEq(hook.shares(bob), shares, "the caller owns what was minted");
        assertEq(hook.shares(address(metaVifi)), 0, "the core paid but owns nothing");
        assertEq(hook.shares(address(keeper)), 0, "and neither does the keeper");
    }

    /// @dev The legs leave the depositor in full and nothing is left behind on the core or the
    /// keeper: the core's approvals are exact and the hook takes both.
    function test_addLiquidity_leavesNothingOnTheCoreOrTheKeeper() public {
        DataTypes.Currency memory c = metaVifi.currency(id);
        uint256 coreFt = c.ft.balanceOf(address(metaVifi));
        uint256 coreFiat = IERC20(Addresses.CNGN).balanceOf(address(metaVifi));

        _join(bob, JOIN);

        assertEq(c.ft.balanceOf(bob), 0, "bob paid the whole FT leg");
        assertEq(IERC20(Addresses.CNGN).balanceOf(bob), 0, "and the whole fiat leg");
        assertEq(c.ft.balanceOf(address(metaVifi)), coreFt, "the core's FT is where it was");
        assertEq(IERC20(Addresses.CNGN).balanceOf(address(metaVifi)), coreFiat, "and its fiat");
        assertEq(c.ft.allowance(address(metaVifi), address(c.ssammKey.hooks)), 0, "the approval was spent");
        assertEq(c.ft.balanceOf(address(keeper)), 0, "the keeper holds nothing");
    }

    /// @dev The book records the amount it asked for. This pins that the real cNGN delivered all of
    /// it: the book, the PoolManager's custody and the depositor's loss move by the same amount. A
    /// fee or a burn on transfer would break the first equality.
    function test_addLiquidity_booksExactlyTheFiatThatReachedThePoolManager() public {
        IERC20 fiat = IERC20(Addresses.CNGN);
        uint256 bookBefore = _fiatReserve();
        uint256 managerBefore = fiat.balanceOf(Addresses.POOL_MANAGER);

        _join(bob, JOIN);

        uint256 booked = _fiatReserve() - bookBefore;
        assertEq(booked, JOIN / 1e12, "not vacuous: the book took the fiat leg that bob named");
        assertEq(fiat.balanceOf(Addresses.POOL_MANAGER) - managerBefore, booked, "the PoolManager received it all");
        assertEq(fiat.balanceOf(bob), 0, "and bob paid exactly that");
    }

    function test_addLiquidity_refusesAMintUnderTheCallersFloor() public {
        DataTypes.Currency memory c = metaVifi.currency(id);
        deal(address(c.ft), bob, JOIN);
        fundCNGN(bob, JOIN / 1e12);
        vm.startPrank(bob);
        c.ft.approve(address(keeper), JOIN);
        IERC20(Addresses.CNGN).approve(address(keeper), JOIN / 1e12);
        vm.expectPartialRevert(Errors.Core__SharesBelowMinimum.selector);
        keeper.addLiquidity(id, JOIN, JOIN / 1e12, type(uint256).max);
        vm.stopPrank();
    }

    /// @dev A closed currency takes no deposit: its book only pays out, through `claimBook`.
    function test_addLiquidity_refusesATerminatedCurrency() public {
        _terminate(id);
        DataTypes.Currency memory c = metaVifi.currency(id);
        deal(address(c.ft), bob, JOIN);
        fundCNGN(bob, JOIN / 1e12);
        vm.startPrank(bob);
        c.ft.approve(address(keeper), JOIN);
        IERC20(Addresses.CNGN).approve(address(keeper), JOIN / 1e12);
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__CurrencyTerminated.selector, id));
        keeper.addLiquidity(id, JOIN, JOIN / 1e12, 1);
        vm.stopPrank();
    }

    /// @dev A pause refuses a deposit, and the deposit mints shares again once the pause is released.
    /// @dev Re-pinned: this test asserted that a pause did not refuse a deposit. The ssAMM user doors now follow the
    /// pause, so the keeper refuses it with the currency's own error.
    function test_addLiquidity_isRefusedWhilePaused() public {
        metaVifi.pause(false, id, 1 days); // this test holds the Guardian
        assertTrue(_isPaused(metaVifi, id), "not vacuous: the currency is stopped");
        DataTypes.Currency memory c = metaVifi.currency(id);
        deal(address(c.ft), bob, JOIN);
        fundCNGN(bob, JOIN / 1e12);
        bytes memory refused = abi.encodeWithSelector(
            bytes4(keccak256("ssAMM__CurrencyPaused(bytes32,uint256)")), id, block.timestamp + 1 days
        );
        vm.startPrank(bob);
        c.ft.approve(address(keeper), JOIN);
        IERC20(Addresses.CNGN).approve(address(keeper), JOIN / 1e12);
        vm.expectRevert(refused);
        keeper.addLiquidity(id, JOIN, JOIN / 1e12, 1);
        vm.stopPrank();

        metaVifi.pause(false, id, 0);
        assertGt(_join(bob, JOIN), 0, "released, the deposit mints shares");
    }

    function test_swap_liveCurrencySettles() public {
        DataTypes.Currency memory c = metaVifi.currency(id);
        ssAMMSwapRouter swapper = new ssAMMSwapRouter(metaVifi.poolManager());
        uint256 amountIn = 10e6;
        fundCNGN(address(swapper), amountIn);
        bool zeroForOne = V4Currency.unwrap(c.ssammKey.currency0) == c.rwaFiat;

        swapper.swap(
            c.ssammKey,
            SwapParams({
                zeroForOne: zeroForOne,
                amountSpecified: -int256(amountIn),
                sqrtPriceLimitX96: zeroForOne ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1
            })
        );

        assertGt(c.ft.balanceOf(address(swapper)), 0, "the live swap settles FT");
    }

    function test_syncTheta_checksTheCallerBeforeTheTerminationGate() public {
        address hook = address(_ssamm(id));
        vm.prank(hook);
        metaVifi.syncTheta(id);

        _terminate(id);
        address stranger = makeAddr("stranger");
        vm.prank(stranger);
        vm.expectRevert(
            abi.encodeWithSelector(Errors.Core__NotAuthorized.selector, stranger, MetaVifi.syncTheta.selector)
        );
        metaVifi.syncTheta(id);

        // Any new hook-to-core path that syncs theta must account for this gate.
        vm.prank(hook);
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__CurrencyTerminated.selector, id));
        metaVifi.syncTheta(id);
    }

    function test_removeLiquidity_releasesSharesAfterTermination() public {
        _terminate(id);
        uint256 held = _ssamm(id).shares(issuer);
        vm.prank(issuer);
        uint256 unlockAt = keeper.requestRemoveLiquidity(id, held);
        vm.warp(unlockAt);

        (uint256 ftOut, uint256 fiatOut) = _remove(issuer);

        assertGt(ftOut, 0, "the holder recovered FT");
        assertGt(fiatOut, 0, "the holder recovered rwaFiat");
        assertEq(_ssamm(id).pendingShares(issuer), 0, "the pending position was released");
    }

    function test_directAddLiquidityOnTheHookIsRefused() public {
        ssAMMHook hook = _ssamm(id);
        vm.expectRevert(Errors.ssAMM__NotMetaVifi.selector);
        hook.addLiquidity(_addParams(bob));
    }

    /// @dev Every liquidity door on the hook is the core's, the removals included.
    function test_directRemovalsOnTheHookAreRefused() public {
        ssAMMHook hook = _ssamm(id);
        vm.expectRevert(Errors.ssAMM__NotMetaVifi.selector);
        hook.requestRemoveLiquidity(issuer, 1);
        vm.expectRevert(Errors.ssAMM__NotMetaVifi.selector);
        hook.removeLiquidity(_removeParams(issuer));
        vm.expectRevert(Errors.ssAMM__NotMetaVifi.selector);
        hook.claimBook(issuer);
        vm.expectRevert(Errors.ssAMM__NotMetaVifi.selector);
        hook.sweep(bob, bob);
    }

    /// @dev The core's four doors admit only the bound keeper (D112, D115): the test contract holds
    /// every role and is still refused.
    function test_coreLiquidityDoorsRefuseAnyoneButTheKeeper() public {
        vm.expectRevert(Errors.Core__NotKeeper.selector);
        metaVifi.addLiquidity(id, address(this), 1, 1, 0);
        vm.expectRevert(Errors.Core__NotKeeper.selector);
        metaVifi.requestRemoveLiquidity(id, issuer, 1);
        vm.expectRevert(Errors.Core__NotKeeper.selector);
        metaVifi.removeLiquidity(id, issuer, 0, 0);
        vm.expectRevert(Errors.Core__NotKeeper.selector);
        metaVifi.claimBook(id, issuer);
        vm.expectRevert(Errors.Core__NotKeeper.selector);
        metaVifi.sweepssAMM(id);
    }

    function test_hookNeverUnlocks() public {
        ssAMMHook hook = _ssamm(id);
        vm.prank(Addresses.POOL_MANAGER);
        vm.expectRevert(Errors.ssAMM__NoUnlock.selector);
        hook.unlockCallback("");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                  Cooldown and release (D117)               */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Canon's cooldown (`core-maths.md:514`): the shares leave `S_G`, so rent stops at once,
    /// and still own their reserves, so a swap through the pool during `tau` moves what the pending
    /// owner is later paid, pro rata on the whole supply.
    function test_requestRemove_stopsRentAndKeepsReserveOwnership() public {
        ssAMMHook hook = _ssamm(id);
        uint256 shares = _join(bob, JOIN);
        _route(ROUTE_IN);
        uint256 earned = hook.claimableRent(bob);
        assertGt(earned, 0, "not vacuous: bob's shares earned rent while active");

        uint256 sG = hook.totalShares();
        vm.prank(bob);
        uint256 unlockAt = keeper.requestRemoveLiquidity(id, shares);

        assertEq(unlockAt, block.timestamp + SSAMM_TAU, "tau starts now");
        assertEq(hook.unlockAt(bob), unlockAt, "and is recorded against bob");
        assertEq(hook.totalShares(), sG - shares, "S_G fell by the shares: rent stops at once");
        assertEq(hook.totalPending(), shares, "they moved to the pending class");
        assertEq(hook.pendingShares(bob), shares, "on bob's own row");
        assertEq(hook.shares(bob), 0, "bob has no active shares left");
        assertEq(hook.claimableRent(bob), earned, "the rent settled at the request");

        // A fee-bearing route during tau: it pays rent to the active book only, and its ssAMM hop
        // moves the reserves the pending shares still own.
        uint256 issuerRent = hook.claimableRent(issuer);
        (uint256 r0Before, uint256 r1Before) = hook.reserves();
        _route(ROUTE_IN);
        assertEq(hook.claimableRent(bob), earned, "the pending shares earned no rent");
        assertGt(hook.claimableRent(issuer), issuerRent, "the active book did");
        (uint256 r0, uint256 r1) = hook.reserves();
        assertTrue(r0 != r0Before && r1 != r1Before, "the swap moved the pool the pending shares own");

        vm.warp(unlockAt);
        uint256 supply = hook.totalShares() + hook.totalPending();
        (uint256 exp0, uint256 exp1) = (Math.mulDiv(r0, shares, supply), Math.mulDiv(r1, shares, supply));
        (uint256 ftOut, uint256 fiatOut) = _remove(bob);
        (uint256 expFt, uint256 expFiat) = _ftIs0() ? (exp0, exp1) : (exp1, exp0);
        assertEq(ftOut, expFt, "paid the post-swap FT reserve pro rata on active plus pending");
        assertEq(fiatOut, expFiat, "and the post-swap fiat reserve the same way");
    }

    function test_remove_beforeTauReverts() public {
        uint256 shares = _join(bob, JOIN);
        vm.prank(bob);
        uint256 unlockAt = keeper.requestRemoveLiquidity(id, shares);

        vm.warp(unlockAt - 1);
        vm.prank(bob);
        vm.expectRevert(abi.encodeWithSelector(Errors.ssAMM__CommitmentLocked.selector, unlockAt));
        keeper.removeLiquidity(id, 0, 0);
    }

    /// @dev After `tau`, the owner is paid both legs pro rata and the pending class clears.
    function test_remove_afterTauPaysProRataToTheOwner() public {
        ssAMMHook hook = _ssamm(id);
        DataTypes.Currency memory c = metaVifi.currency(id);
        uint256 shares = _join(bob, JOIN);
        vm.prank(bob);
        uint256 unlockAt = keeper.requestRemoveLiquidity(id, shares);
        vm.warp(unlockAt);

        (uint256 r0, uint256 r1) = hook.reserves();
        uint256 supply = hook.totalShares() + hook.totalPending();
        (uint256 exp0, uint256 exp1) = (Math.mulDiv(r0, shares, supply), Math.mulDiv(r1, shares, supply));
        (uint256 expFt, uint256 expFiat) = _ftIs0() ? (exp0, exp1) : (exp1, exp0);

        (uint256 ftOut, uint256 fiatOut) = _remove(bob);

        assertEq(ftOut, expFt, "the FT leg, pro rata");
        assertEq(fiatOut, expFiat, "the fiat leg, pro rata");
        assertEq(c.ft.balanceOf(bob), ftOut, "paid to bob directly");
        assertEq(IERC20(Addresses.CNGN).balanceOf(bob), fiatOut, "both legs");
        // The genesis book is balanced only to the rwaFiat's 6-dp floor, so a balanced join takes
        // back its deposit to within a part in a million, not to the wei.
        assertApproxEqRel(ftOut, JOIN, 1e12, "and it is what bob put in");
        assertEq(hook.pendingShares(bob), 0, "the pending row cleared");
        assertEq(hook.totalPending(), 0, "and the class with it");
        assertEq(hook.unlockAt(bob), 0, "and the clock");
    }

    /// @dev The mirror of the deposit check: on exit the book, the PoolManager's custody and the
    /// owner's gain all move by the same fiat amount.
    function test_remove_booksExactlyTheFiatThatLeftThePoolManager() public {
        IERC20 fiat = IERC20(Addresses.CNGN);
        uint256 shares = _join(bob, JOIN);
        vm.prank(bob);
        uint256 unlockAt = keeper.requestRemoveLiquidity(id, shares);
        vm.warp(unlockAt);
        uint256 bookBefore = _fiatReserve();
        uint256 managerBefore = fiat.balanceOf(Addresses.POOL_MANAGER);

        (, uint256 fiatOut) = _remove(bob);

        assertGt(fiatOut, 0, "not vacuous: the exit paid fiat");
        assertEq(bookBefore - _fiatReserve(), fiatOut, "the book gave up what was paid");
        assertEq(managerBefore - fiat.balanceOf(Addresses.POOL_MANAGER), fiatOut, "the PoolManager released that much");
        assertEq(fiat.balanceOf(bob), fiatOut, "and bob received all of it");
    }

    /// @dev The owner is the keeper's caller, so a removal can only ever reach the caller's own
    /// pending row.
    function test_remove_cannotTakeSomeoneElsesPending() public {
        uint256 shares = _join(bob, JOIN);
        vm.prank(bob);
        uint256 unlockAt = keeper.requestRemoveLiquidity(id, shares);
        vm.warp(unlockAt);

        vm.prank(alice);
        vm.expectRevert(Errors.ssAMM__InsufficientShares.selector);
        keeper.removeLiquidity(id, 0, 0);

        assertEq(_ssamm(id).pendingShares(bob), shares, "bob's pending row is untouched");
        assertEq(metaVifi.currency(id).ft.balanceOf(alice), 0, "and alice got nothing");
    }

    /// @dev A second request adds to the pending row and restarts `tau` for all of it.
    function test_requestRemove_again_restartsTau() public {
        ssAMMHook hook = _ssamm(id);
        uint256 shares = _join(bob, JOIN);
        vm.prank(bob);
        uint256 first = keeper.requestRemoveLiquidity(id, shares / 2);
        vm.warp(first - 1);
        vm.prank(bob);
        uint256 second = keeper.requestRemoveLiquidity(id, shares - shares / 2);

        assertEq(second, block.timestamp + SSAMM_TAU, "tau restarted");
        assertEq(hook.pendingShares(bob), shares, "the pending row carries both requests");

        vm.warp(first);
        vm.prank(bob);
        vm.expectRevert(abi.encodeWithSelector(Errors.ssAMM__CommitmentLocked.selector, second));
        keeper.removeLiquidity(id, 0, 0);
    }

    function test_requestRemove_refusesMoreThanTheCallerHolds() public {
        uint256 shares = _join(bob, JOIN);
        vm.prank(bob);
        vm.expectRevert(Errors.ssAMM__InsufficientShares.selector);
        keeper.requestRemoveLiquidity(id, shares + 1);

        vm.prank(alice);
        vm.expectRevert(Errors.ssAMM__InsufficientShares.selector);
        keeper.requestRemoveLiquidity(id, 1);

        vm.prank(bob);
        vm.expectRevert(Errors.ssAMM__InsufficientShares.selector);
        keeper.requestRemoveLiquidity(id, 0);
    }

    /// @dev The base's slippage bounds reach the release, mapped from `(ft, fiat)` to key order.
    function test_remove_refusesAPayoutUnderTheCallersFloor() public {
        uint256 shares = _join(bob, JOIN);
        vm.prank(bob);
        uint256 unlockAt = keeper.requestRemoveLiquidity(id, shares);
        vm.warp(unlockAt);

        vm.prank(bob);
        vm.expectRevert(BaseCustomAccounting.TooMuchSlippage.selector);
        keeper.removeLiquidity(id, 2 * JOIN, 0);
    }

    /// @dev D118: a joiner after a request is priced against active PLUS pending supply, since the
    /// pending shares still own `dBefore`.
    function test_newJoinerIsPricedAgainstActivePlusPending() public {
        ssAMMHook hook = _ssamm(id);
        uint256 shares = _join(bob, JOIN);
        vm.prank(bob);
        keeper.requestRemoveLiquidity(id, shares);
        assertGt(hook.totalPending(), 0, "not vacuous: there is a pending class");

        (uint256 r0, uint256 r1) = hook.reserves();
        (uint256 s0, uint256 s1) = hook.wadScales();
        uint256 fiat = JOIN / 1e12;
        (uint256 a0, uint256 a1) = _ftIs0() ? (JOIN, fiat) : (fiat, JOIN);
        uint256 dBefore = _d(r0 * s0, r1 * s1);
        uint256 dAfter = _d((r0 + a0) * s0, (r1 + a1) * s1);
        uint256 supply = hook.totalShares() + hook.totalPending();

        uint256 minted = _join(alice, JOIN);

        assertEq(minted, Math.mulDiv(supply, dAfter - dBefore, dBefore), "supply is active plus pending");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                The book after termination                  */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev After Theorem 2, `claimBook` takes active and pending shares at once with no `tau`.
    function test_claimBook_afterTerminationSkipsTau() public {
        ssAMMHook hook = _ssamm(id);
        DataTypes.Currency memory c = metaVifi.currency(id);
        uint256 shares = _join(bob, JOIN);
        vm.prank(bob);
        keeper.requestRemoveLiquidity(id, shares / 2);
        _terminate(id);

        (uint256 r0, uint256 r1) = hook.reserves();
        uint256 supply = hook.totalShares() + hook.totalPending();
        (uint256 exp0, uint256 exp1) = (Math.mulDiv(r0, shares, supply), Math.mulDiv(r1, shares, supply));
        (uint256 expFt, uint256 expFiat) = _ftIs0() ? (exp0, exp1) : (exp1, exp0);

        vm.prank(bob);
        (uint256 ftOut, uint256 fiatOut) = keeper.claimBook(id);

        assertEq(ftOut, expFt, "active plus pending, the FT leg, well before tau");
        assertEq(fiatOut, expFiat, "and the fiat leg");
        assertEq(c.ft.balanceOf(bob), ftOut, "paid to bob");
        assertEq(hook.shares(bob) + hook.pendingShares(bob), 0, "both rows cleared");
        assertEq(hook.totalPending(), 0, "the pending class with them");
    }

    /// @dev On a live currency `claimBook` would be a way round `tau`, so the core refuses it.
    function test_claimBook_refusesALiveCurrency() public {
        _join(bob, JOIN);
        vm.prank(bob);
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__NotTerminated.selector, id));
        keeper.claimBook(id);
    }

    /// @dev A pending owner keeps the rent their shares earned before the request, and collects it
    /// after taking the book (D96).
    function test_claimBook_leavesTheSettledRentToCollect() public {
        ssAMMHook hook = _ssamm(id);
        uint256 shares = _join(bob, JOIN);
        _route(ROUTE_IN);
        vm.prank(bob);
        keeper.requestRemoveLiquidity(id, shares);
        uint256 earned = hook.claimableRent(bob);
        assertGt(earned, 0, "not vacuous");
        _terminate(id);

        vm.prank(bob);
        keeper.claimBook(id);

        assertEq(hook.claimableRent(bob), earned, "the rent survives the claim");
        assertEq(metaVifi.claimRent(id, bob), earned, "and pays out");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    The commitment lock                     */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_factoryRefusesAHookWithTauUnderOneDay() public {
        uint256 floor = SSAMM_MIN_COMMITMENT_LOCK;
        ViFiFactory.CurrencyParams memory p = _params("GHS", _deployHookFor(SSAMM_A, floor - 1));
        vm.expectRevert(abi.encodeWithSelector(Errors.Factory__CommitmentLockTooShort.selector, floor - 1));
        _admit(p);
    }

    function test_factoryAdmitsAHookAtExactlyOneDay() public {
        uint256 floor = SSAMM_MIN_COMMITMENT_LOCK;
        bytes32 ghs = _admit(_params("GHS", _deployHookFor(SSAMM_A, floor)));
        assertEq(_ssamm(ghs).commitmentLock(), floor, "canon's floor itself is admitted");
    }

    /// @dev The ruled ceiling, written out here rather than imported, so the test pins the number.
    uint256 internal constant LOCK_CEILING = 90 days;
    /// @dev A bytes4 literal, not `Errors.Factory__CommitmentLockTooLong.selector`, so the expectation
    /// names the exact error bytes the factory must revert with.
    bytes4 internal constant LOCK_TOO_LONG = bytes4(keccak256("Factory__CommitmentLockTooLong(uint256)"));

    function test_factoryRefusesAHookWithTauOneSecondAboveNinetyDays() public {
        ViFiFactory.CurrencyParams memory p = _params("GHS", _deployHookFor(SSAMM_A, LOCK_CEILING + 1));
        vm.expectRevert(abi.encodeWithSelector(LOCK_TOO_LONG, LOCK_CEILING + 1));
        _admit(p);
    }

    function test_factoryRefusesAHookWithTauOfMaxUint() public {
        ViFiFactory.CurrencyParams memory p = _params("GHS", _deployHookFor(SSAMM_A, type(uint256).max));
        vm.expectRevert(abi.encodeWithSelector(LOCK_TOO_LONG, type(uint256).max));
        _admit(p);
    }

    function test_factoryAdmitsAHookAtExactlyNinetyDays() public {
        bytes32 ghs = _admit(_params("GHS", _deployHookFor(SSAMM_A, LOCK_CEILING)));
        assertEq(_ssamm(ghs).commitmentLock(), LOCK_CEILING, "the ceiling itself is admitted");
    }

    /// @dev The unlock time a withdrawal request computes stays in range at the ceiling, so the
    /// overflow a max lock caused cannot be reached through an admitted currency.
    function test_requestRemoveLiquidity_worksAtTheCeilingLock() public {
        bytes32 ghs = _admit(_params("GHS", _deployHookFor(SSAMM_A, LOCK_CEILING)));
        uint256 held = _ssamm(ghs).shares(issuer);
        assertGt(held, 0, "not vacuous: the Issuer holds the genesis book");
        vm.prank(issuer);
        uint256 unlockAt = keeper.requestRemoveLiquidity(ghs, held);
        assertEq(unlockAt, block.timestamp + LOCK_CEILING, "the request unlocks at the ceiling");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    Seed at birth (D116)                    */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_createCurrency_seedsThessAMMInTheSameCall() public {
        bytes32 ghs = _admit(_params("GHS", _deployHookFor(SSAMM_A)));
        ssAMMHook hook = _ssamm(ghs);
        (uint256 wF, uint256 rwaAmount) = factory.seedAmounts(ghs);
        assertGt(hook.totalShares(), 0, "S_G > 0 from birth (core-maths:534)");
        assertGt(hook.shares(issuer), 0, "the issuer owns the genesis shares");
        assertEq(hook.shares(issuer), hook.totalShares() - SSAMM_MINIMUM_LIQUIDITY, "all of them");
        assertEq(metaVifi.currency(ghs).ft.balanceOf(issuer), 0, "W_F went to the pool, not the issuer");
        (uint256 r0, uint256 r1) = hook.reserves();
        (uint256 ftLeg, uint256 fiatLeg) = V4Currency.unwrap(metaVifi.currency(ghs).ssammKey.currency0)
            == address(metaVifi.currency(ghs).ft)
            ? (r0, r1)
            : (r1, r0);
        assertEq(ftLeg, wF, "the whole W_F is the FT reserve");
        assertEq(fiatLeg, rwaAmount, "paired with the issuer's rwaFiat");
    }

    /// @dev A signed consent is not enough on its own: Permit2 still moves the seed by
    /// `transferFrom`, so an Issuer that never approved Permit2 for its rwaFiat is refused there.
    function test_createCurrency_revertsWithoutTheIssuersPermit2Approval() public {
        ViFiFactory.CurrencyParams memory p = _params("GHS", _deployHookFor(SSAMM_A));
        vm.prank(issuer);
        IERC20(Addresses.CNGN).approve(Addresses.PERMIT2, 0);
        // Permit2 moves tokens through solmate's `SafeTransferLib`, which reports any refused
        // `transferFrom` by this string.
        vm.expectRevert(bytes("TRANSFER_FROM_FAILED"));
        _admit(p);
    }

    /// @dev The genesis shares are ordinary shares: the Issuer's exit waits out `tau` too.
    function test_genesisSharesAreSubjectToTau() public {
        uint256 held = _ssamm(id).shares(issuer);
        vm.prank(issuer);
        uint256 unlockAt = keeper.requestRemoveLiquidity(id, held);

        vm.prank(issuer);
        vm.expectRevert(abi.encodeWithSelector(Errors.ssAMM__CommitmentLocked.selector, unlockAt));
        keeper.removeLiquidity(id, 0, 0);
    }

    function test_seedCurrencyStableLegIsGone() public {
        (bool ok,) = address(factory).call(abi.encodeWithSignature("seedCurrencyStableLeg(bytes32)", id));
        assertFalse(ok, "the issuer-called seed no longer exists");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                          Helpers                           */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                The unowned residue                   */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice Tokens sent straight to the hook never enter the reserve ledger, so no share owns
    /// them. The sweep sends the FT into the core's parked book and the rwaFiat to the Issuer, and
    /// leaves the reserves and every share row where they were.
    /// @dev Production change this catches: a sweep that pays out of the reserves while a share is
    /// live, or books the FT anywhere but `zF`.
    function test_sweep_paysOutTokensSentStraightToTheHook() public {
        ssAMMHook hook = _ssamm(id);
        DataTypes.Currency memory c = metaVifi.currency(id);
        (uint256 r0, uint256 r1) = hook.reserves();
        uint256 supply = hook.totalShares();
        uint256 issuerFiat = IERC20(Addresses.CNGN).balanceOf(issuer);
        deal(address(c.ft), address(hook), 7e18);
        fundCNGN(address(hook), 3e6);

        (uint256 ftToZF, uint256 fiatToIssuer) = keeper.sweepssAMM(id);

        assertEq(ftToZF, 7e18, "the donated FT");
        assertEq(fiatToIssuer, 3e6, "the donated rwaFiat");
        assertEq(metaVifi.currency(id).zF, c.zF + 7e18, "booked into the parked fiat book");
        assertEq(IERC20(Addresses.CNGN).balanceOf(issuer), issuerFiat + 3e6, "paid to the Issuer");
        (uint256 a0, uint256 a1) = hook.reserves();
        assertEq(a0, r0, "the reserves are untouched");
        assertEq(a1, r1, "on both legs");
        assertEq(hook.totalShares(), supply, "and so is every share");
    }

    /// @notice While any Guarantor holds a share, the reserves are theirs, so a sweep with nothing
    /// donated moves nothing.
    function test_sweep_movesNothingWhileAShareIsLive() public {
        ssAMMHook hook = _ssamm(id);
        uint256 zF = metaVifi.currency(id).zF;

        (uint256 ftToZF, uint256 fiatToIssuer) = keeper.sweepssAMM(id);

        assertEq(ftToZF + fiatToIssuer, 0, "nothing to sweep");
        assertEq(metaVifi.currency(id).zF, zF, "the parked book did not move");
        assertEq(hook.shares(address(0)), SSAMM_MINIMUM_LIQUIDITY, "the locked row stands");
    }

    /// @notice Once the last Guarantor has left, the locked `address(0)` row is the only owner of
    /// what remains. The sweep takes the whole pool and resets the row, so the pool reopens from
    /// empty reserves the way genesis opened it.
    /// @dev Production change this catches: a sweep that empties the reserves but leaves the
    /// locked row, which bricks the next deposit on `dBefore == 0`.
    function test_sweep_afterTheLastExitTakesThePoolAndReopensIt() public {
        ssAMMHook hook = _ssamm(id);
        DataTypes.Currency memory c = metaVifi.currency(id);
        uint256 issued = hook.shares(issuer);
        vm.prank(issuer);
        uint256 unlocksAt = keeper.requestRemoveLiquidity(id, issued);
        vm.warp(unlocksAt);
        _remove(issuer);
        assertEq(hook.totalShares(), SSAMM_MINIMUM_LIQUIDITY, "only the locked row is left");

        (uint256 r0, uint256 r1) = hook.reserves();
        (uint256 rFt, uint256 rFiat) = _ftIs0() ? (r0, r1) : (r1, r0);
        uint256 issuerFiat = IERC20(Addresses.CNGN).balanceOf(issuer);
        uint256 zF = metaVifi.currency(id).zF;

        (uint256 ftToZF, uint256 fiatToIssuer) = keeper.sweepssAMM(id);

        assertEq(ftToZF, rFt, "the whole FT reserve");
        assertEq(fiatToIssuer, rFiat, "the whole rwaFiat reserve");
        assertEq(metaVifi.currency(id).zF, zF + rFt, "into the parked fiat book");
        assertEq(IERC20(Addresses.CNGN).balanceOf(issuer), issuerFiat + rFiat, "and to the Issuer");
        (uint256 a0, uint256 a1) = hook.reserves();
        assertEq(a0 + a1, 0, "the reserves are empty");
        assertEq(hook.totalShares(), 0, "the locked row is reset");
        assertEq(hook.shares(address(0)), 0, "to zero");
        assertEq(c.ft.balanceOf(address(metaVifi)) >= metaVifi.currency(id).zF, true, "the parked book is backed");

        uint256 shares = _join(bob, JOIN);
        assertEq(hook.totalShares(), shares + SSAMM_MINIMUM_LIQUIDITY, "the next deposit opens it as genesis did");
    }

    /// @notice The usual road to an ownerless pool: the currency terminates and its last Guarantor
    /// takes their book in kind. The sweep then books the leftover FT into the closed currency's
    /// parked fiat.
    function test_sweep_afterTheLastClaimBookOnATerminatedCurrency() public {
        ssAMMHook hook = _ssamm(id);
        _terminate(id);
        vm.prank(issuer);
        keeper.claimBook(id);
        (uint256 r0, uint256 r1) = hook.reserves();
        uint256 rFt = _ftIs0() ? r0 : r1;
        uint256 zF = metaVifi.currency(id).zF;

        (uint256 ftToZF,) = keeper.sweepssAMM(id);

        assertEq(ftToZF, rFt, "the locked row's FT slice");
        assertEq(metaVifi.currency(id).zF, zF + rFt, "booked into the closed currency's parked fiat");
        assertEq(hook.totalShares(), 0, "and the row is reset");
    }

    /// @notice A pending share still owns its slice (D118), so the reset waits for it.
    function test_sweep_leavesThePoolWhileAShareIsPending() public {
        ssAMMHook hook = _ssamm(id);
        uint256 issued = hook.shares(issuer);
        vm.prank(issuer);
        keeper.requestRemoveLiquidity(id, issued);
        (uint256 r0, uint256 r1) = hook.reserves();

        (uint256 ftToZF, uint256 fiatToIssuer) = keeper.sweepssAMM(id);

        assertEq(ftToZF + fiatToIssuer, 0, "nothing to sweep");
        (uint256 a0, uint256 a1) = hook.reserves();
        assertEq(a0, r0, "the pending owner's reserves stay");
        assertEq(a1, r1, "on both legs");
    }

    function _ftIs0() internal view returns (bool) {
        DataTypes.Currency memory c = metaVifi.currency(id);
        return V4Currency.unwrap(c.ssammKey.currency0) == address(c.ft);
    }

    /// @dev The fiat leg of the hook's reserve ledger.
    function _fiatReserve() internal view returns (uint256) {
        (uint256 r0, uint256 r1) = _ssamm(id).reserves();
        return _ftIs0() ? r1 : r0;
    }

    /// @dev A balanced deposit through the keeper: `ftAmount` FT and the same value of cNGN.
    function _join(address who, uint256 ftAmount) internal returns (uint256 shares) {
        DataTypes.Currency memory c = metaVifi.currency(id);
        uint256 fiat = ftAmount / 1e12;
        deal(address(c.ft), who, ftAmount);
        fundCNGN(who, fiat);
        vm.startPrank(who);
        c.ft.approve(address(keeper), ftAmount);
        IERC20(Addresses.CNGN).approve(address(keeper), fiat);
        shares = keeper.addLiquidity(id, ftAmount, fiat, 1);
        vm.stopPrank();
    }

    function _remove(address who) internal returns (uint256 ftOut, uint256 fiatOut) {
        vm.prank(who);
        (ftOut, fiatOut) = keeper.removeLiquidity(id, 0, 0);
    }

    /// @dev USDC to fiat through the VARQ pool and then the ssAMM: the fee accrues rent and the
    /// ssAMM hop moves its reserves.
    function _route(uint256 usdcIn) internal {
        address swapper = makeAddr("swapper");
        fundUSDC(swapper, usdcIn);
        vm.startPrank(swapper);
        IERC20(Addresses.USDC).approve(address(router), usdcIn);
        router.usdcToFiat(id, usdcIn, 0, swapper);
        vm.stopPrank();
    }

    /// @dev The governance door: the Guardian co-signs and the Curator declares, both held by this
    /// contract.
    function _addParams(address owner) internal view returns (BaseCustomAccounting.AddLiquidityParams memory) {
        return BaseCustomAccounting.AddLiquidityParams({
            amount0Desired: 1e18,
            amount1Desired: 1e6,
            amount0Min: 0,
            amount1Min: 0,
            deadline: block.timestamp,
            tickLower: 0,
            tickUpper: 0,
            userInputSalt: bytes32(uint256(uint160(owner)))
        });
    }

    function _removeParams(address owner) internal view returns (BaseCustomAccounting.RemoveLiquidityParams memory) {
        return BaseCustomAccounting.RemoveLiquidityParams({
            liquidity: 0,
            amount0Min: 0,
            amount1Min: 0,
            deadline: block.timestamp,
            tickLower: 0,
            tickUpper: 0,
            userInputSalt: bytes32(uint256(uint160(owner)))
        });
    }

    /// @dev `ssAMMMath.d` at this suite's `A`, over WAD reserves.
    function _d(uint256 x, uint256 y) internal pure returns (uint256) {
        return ssAMMMath.d(x, y, SSAMM_A);
    }
}

contract TerminatedSsAMMHandler is Test {
    ssAMMSwapRouter internal immutable i_swapper;
    IPoolManager internal immutable i_poolManager;
    bool internal immutable i_ftIsCurrency0;
    PoolKey internal key;
    bytes32 internal immutable i_expectedRevert;

    uint256 public rejectedSwaps;
    bool public unexpectedResult;

    constructor(ssAMMSwapRouter _swapper, IPoolManager _poolManager, PoolKey memory _key, address _ft, bytes32 _id) {
        i_swapper = _swapper;
        i_poolManager = _poolManager;
        i_ftIsCurrency0 = V4Currency.unwrap(_key.currency0) == _ft;
        key = _key;
        i_expectedRevert = keccak256(
            abi.encodeWithSelector(
                CustomRevert.WrappedError.selector,
                address(_key.hooks),
                IHooks.beforeSwap.selector,
                abi.encodeWithSelector(Errors.Core__CurrencyTerminated.selector, _id),
                abi.encodeWithSelector(Hooks.HookCallFailed.selector)
            )
        );
    }

    function swap(bool zeroForOne, bool exactOutput, uint256 amountSeed) external {
        bool specifiedIsCurrency0 = zeroForOne != exactOutput;
        uint256 unit = specifiedIsCurrency0 == i_ftIsCurrency0 ? 1e18 : 1e6;
        int256 amount = int256(bound(amountSeed, 1, 10) * unit);
        SwapParams memory params = SwapParams({
            zeroForOne: zeroForOne,
            amountSpecified: exactOutput ? amount : -amount,
            sqrtPriceLimitX96: zeroForOne ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1
        });

        try i_swapper.swap(key, params) {
            unexpectedResult = true;
        } catch (bytes memory reason) {
            if (keccak256(reason) == i_expectedRevert) rejectedSwaps++;
            else unexpectedResult = true;
        }
    }

    function bookHash() external view returns (bytes32) {
        (uint256 reserve0, uint256 reserve1) = ssAMMHook(address(key.hooks)).reserves();
        IERC20 token0 = IERC20(V4Currency.unwrap(key.currency0));
        IERC20 token1 = IERC20(V4Currency.unwrap(key.currency1));
        return keccak256(
            abi.encode(
                reserve0,
                reserve1,
                token0.balanceOf(address(i_poolManager)),
                token1.balanceOf(address(i_poolManager)),
                token0.balanceOf(address(i_swapper)),
                token1.balanceOf(address(i_swapper))
            )
        );
    }
}

/// forge-config: default.invariant.fail-on-revert = true
/// forge-config: pr.invariant.fail-on-revert = true
/// forge-config: ci.invariant.fail-on-revert = true
/// forge-config: nightly.invariant.fail-on-revert = true
/// forge-config: debug.invariant.fail-on-revert = true
contract ssAMMSwapTerminationTest is ssAMMLiquidityFixture {
    error UnexpectedSettlement();

    TerminatedSsAMMHandler internal handler;
    bytes32 internal terminatedBook;

    function setUp() public override {
        super.setUp();
        DataTypes.Currency memory c = metaVifi.currency(id);
        ssAMMSwapRouter swapper = new ssAMMSwapRouter(metaVifi.poolManager());
        fundUSDC(address(router), ROUTE_IN);
        router.expansion(id, ROUTE_IN, address(swapper));
        fundCNGN(address(swapper), 100_000e6);
        assertGe(c.ft.balanceOf(address(swapper)), 100_000e18, "router has FT for both swap modes");
        assertGe(IERC20(c.rwaFiat).balanceOf(address(swapper)), 100_000e6, "router has rwaFiat for both swap modes");

        _terminate(id);
        assertTrue(metaVifi.currency(id).terminated, "the currency has closed");
        // The rejection must surface before either input leg reaches settlement.
        bytes memory transferToManager =
            abi.encodeWithSelector(IERC20.transfer.selector, address(metaVifi.poolManager()));
        bytes memory settlement = abi.encodeWithSelector(UnexpectedSettlement.selector);
        vm.mockCallRevert(address(c.ft), transferToManager, settlement);
        vm.mockCallRevert(c.rwaFiat, transferToManager, settlement);

        handler = new TerminatedSsAMMHandler(swapper, metaVifi.poolManager(), c.ssammKey, address(c.ft), id);
        terminatedBook = handler.bookHash();

        bytes4[] memory selectors = new bytes4[](1);
        selectors[0] = TerminatedSsAMMHandler.swap.selector;
        targetContract(address(handler));
        targetSelector(FuzzSelector({addr: address(handler), selectors: selectors}));
        targetSender(makeAddr("invariantSender"));
    }

    function test_swap_refusesTerminatedCurrencyInBothDirectionsAndModes() public {
        handler.swap(true, false, 1);
        handler.swap(false, false, 1);
        handler.swap(true, true, 1);
        handler.swap(false, true, 1);

        assertEq(handler.rejectedSwaps(), 4, "all swaps revert with the wrapped termination error");
        assertEq(handler.bookHash(), terminatedBook, "neither reserves nor token balances moved");
    }

    function invariant_terminatedBookRejectsSwapsAndPreservesReserves() public view {
        assertFalse(handler.unexpectedResult(), "swap must revert with the wrapped termination error");
        assertEq(handler.bookHash(), terminatedBook, "neither reserves nor token balances moved");
    }

    function afterInvariant() public view {
        assertGt(handler.rejectedSwaps(), 0, "the handler reached the termination gate");
    }
}
