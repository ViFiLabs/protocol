// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";

import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";

import {IUnlockCallback} from "v4-core/src/interfaces/callback/IUnlockCallback.sol";

import {SwapParams} from "v4-core/src/types/PoolOperation.sol";

import {PoolKey} from "v4-core/src/types/PoolKey.sol";

import {BalanceDelta} from "v4-core/src/types/BalanceDelta.sol";

import {Currency as V4Currency} from "v4-core/src/types/Currency.sol";

import {TickMath} from "v4-core/src/libraries/TickMath.sol";

import {HolderCutFixture} from "test/utils/HolderCutFixture.sol";

import {CoreCaller} from "test/TestSwapper.sol";

import {AYC_ROUNDING_DUST} from "src/MetaVifi.sol";
import {Addresses} from "script/helpers/Addresses.sol";

import {ssAMMHook} from "src/hooks/ssAMMHook.sol";

import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";

/// @notice A bare v4 caller that sells one token into a pool, exact-in, and takes the other. The seller of
/// vFiat into the ssAMM
contract SsammSeller is IUnlockCallback {
    using SafeERC20 for IERC20;

    IPoolManager internal immutable poolManager;

    constructor(IPoolManager _poolManager) {
        poolManager = _poolManager;
    }

    function sell(PoolKey memory key, bool zeroForOne, address tokenIn, address tokenOut, uint256 amountIn, address to)
        external
        returns (uint256 out)
    {
        out = abi.decode(poolManager.unlock(abi.encode(key, zeroForOne, tokenIn, tokenOut, amountIn, to)), (uint256));
    }

    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        require(msg.sender == address(poolManager), "SsammSeller: not the PoolManager");
        (PoolKey memory key, bool zeroForOne, address tokenIn, address tokenOut, uint256 amountIn, address to) =
            abi.decode(data, (PoolKey, bool, address, address, uint256, address));
        poolManager.sync(V4Currency.wrap(tokenIn));
        IERC20(tokenIn).safeTransfer(address(poolManager), amountIn);
        poolManager.settle();
        BalanceDelta delta = poolManager.swap(
            key,
            SwapParams({
                zeroForOne: zeroForOne,
                amountSpecified: -int256(amountIn),
                sqrtPriceLimitX96: zeroForOne ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1
            }),
            ""
        );
        uint256 out = uint256(uint128(zeroForOne ? delta.amount1() : delta.amount0()));
        poolManager.take(V4Currency.wrap(tokenOut), to, out);
        return abi.encode(out);
    }
}

/// @notice The window between a venue loss and the `markYield` that books it. A loss past the Vault's books, every
/// position and the rent is not read by `contraction`, so a vFiat holder of a live currency, and a Guarantor whose
/// removal request has matured, can leave at full value ahead of the cut that the raise then places on the claims
/// that stay. These tests pin that behaviour as accepted, with its bound: the exits move the cut onto the claims
/// that stay, and what those claims cannot carry stays unbooked against the reservation. Every figure is the
/// fixture's: one Morpho venue, one NGN currency at a fee of 30 bps (mainnet is 20 bps), a holder with 20,000 USDC
/// of vFiat and a Guarantor that owns the whole ssAMM pool
contract HolderExitWindowTest is HolderCutFixture {
    uint256 internal constant MAX_BPS = 10_000;
    uint256 internal constant SMALL_EXIT_BPS = 2_500;
    uint256 internal constant LARGE_EXIT_BPS = 9_500;
    uint256 internal constant SMALL_EXACT_OUT = 5_000e6;
    uint256 internal constant LARGE_EXACT_OUT = 18_000e6;
    // What a large exit leaves unbooked, at the least, in the fixture.
    uint256 internal constant LARGE_UNBOOKED = 5_000e6;
    // The Guarantor's removal lock in the fixture. The shipped configuration sets 7 days; the fixture's oracle goes
    // stale past three days, so the fixture runs the floor.
    uint256 internal constant GUARANTOR_LOCK = 1 days;
    // The fuzzed cut spans the least that closes the currency through twice the holders' whole claims.
    uint256 internal constant MIN_CUT = 1_000e6;
    uint256 internal constant MAX_CUT = 60_000e6;
    uint256 internal constant SALE_BPS = 4_000;
    uint256 internal constant BUYER_USDC = 20_000e6;
    // A buyer in the window ends with less than this share of what it paid in, in the fixture.
    uint256 internal constant BUYER_LOSS_FLOOR_PCT = 70;
    // What the bound leaves in the deep tail, at the most: the exit's own fee and curve impact, in the fixture.
    uint256 internal constant TAIL_ROOM_BPS = 100;
    // The share of the cut that everyone-exits leaves unbooked, at the least, at the fixture's 30 bps.
    uint256 internal constant WHOLE_CUT_FLOOR_BPS = 9_600;

    /// @dev What one path records. A path runs from a snapshot and is reverted, so it lives in memory
    struct Run {
        bool terminated;
        uint256 exitFt; // the holder's vFiat that left through contraction
        uint256 exitPaid; // what that exit paid
        uint256 holderClaim; // the claim of the vFiat the holder kept
        uint256 holderPaid; // what claimFiat paid for it
        uint256 guarantorFt; // the vFiat the Guarantor took out of the pool
        uint256 guarantorRemoveUsdc; // the USDC that removeLiquidity itself paid
        uint256 guarantorExit; // what contraction paid the Guarantor for that vFiat
        uint256 guarantorRwa; // the rwaFiat the Guarantor took out of the pool, raw
        uint256 guarantorClaim; // the claim of the vFiat the Guarantor kept
        uint256 guarantorPaid; // what claimFiat paid for it
        uint256 lpPaid; // the priced redeemer's payout
        uint256 cut; // sLossU after the marks
        uint256 standing; // sU + sLossU after the marks, before any claim: the claims that stay
        uint256 unbooked;
        uint256 maxDraw;
        uint256 aResU;
    }

    uint256 internal windowOwed; // what the redeemer was owed before the loss
    uint256 internal windowReserved; // aResU before the loss
    uint256 internal windowLoss; // the venue loss

    function setUp() public override {
        super.setUp();
        hookTau = GUARANTOR_LOCK;
    }

    /*  harness  */

    function _hook() internal view returns (ssAMMHook) {
        return ssAMMHook(address(meta.currency(id).ssammKey.hooks));
    }

    function _ft() internal view returns (IERC20) {
        return IERC20(address(meta.currency(id).ft));
    }

    /// @dev The staged system and the loss sized to reach `cut` USDC into the holders' claims, not yet suffered.
    /// With `matured`, the Guarantor has asked to remove its whole pool slice and the lock has run
    function _prepare(uint256 cut, bool matured) internal {
        _stage(EXPAND, 0, false);
        _size(cut, matured);
    }

    /// @dev `_prepare` after the staging: the optional request, then the loss that reaches `cut` into the claims
    function _size(uint256 cut, bool matured) internal {
        if (matured) {
            uint256 held = _hook().shares(issuer);
            vm.prank(issuer);
            uint256 unlockAt = keeper.requestRemoveLiquidity(id, held);
            vm.warp(unlockAt);
        }
        windowOwed = vault.maxWithdraw(lp);
        windowReserved = meta.aResU();
        windowLoss = _lossIntoTheClaims(cut);
    }

    /// @dev The venue falls and nobody has marked it: the redeemer is refused at once
    function _fall() internal {
        _venueLoss(windowLoss);
        assertEq(vault.maxWithdraw(lp), 0, "the vault refuses the redeemer while the loss is unmarked");
    }

    function _exitIn(address who, uint256 ftIn) internal returns (uint256 usdcOut) {
        IERC20 ft = _ft();
        vm.prank(who);
        ft.transfer(address(router), ftIn);
        usdcOut = router.contraction(id, ftIn, who);
    }

    /// @dev What the same exit pays before the venue falls. Runs from a snapshot and reverts
    function _noLossExit(uint256 bps) internal returns (uint256 usdcOut) {
        uint256 snap = vm.snapshotState();
        usdcOut = _exitIn(user, _ft().balanceOf(user) * bps / MAX_BPS);
        vm.revertToState(snap);
    }

    /// @dev Exact-out: the holder asks for `usdcOut` and the router takes the vFiat it needs. The vFiat that the
    /// caller does not use goes back to the holder
    function _exitOut(uint256 usdcOut) internal returns (uint256 ftIn, uint256 paid) {
        CoreCaller caller = new CoreCaller(Addresses.POOL_MANAGER, address(meta));
        IERC20 ft = _ft();
        uint256 held = ft.balanceOf(user);
        vm.prank(user);
        ft.transfer(address(caller), held);
        uint256 before = usdc.balanceOf(user);
        (ftIn,) = caller.contractIO(id, int256(usdcOut), user);
        paid = usdc.balanceOf(user) - before;
        uint256 left = ft.balanceOf(address(caller));
        vm.prank(address(caller));
        ft.transfer(user, left);
    }

    /// @dev What the same exact-out exit costs in vFiat before the venue falls. Runs from a snapshot and reverts
    function _noLossExitOut(uint256 usdcOut) internal returns (uint256 ftIn) {
        uint256 snap = vm.snapshotState();
        (ftIn,) = _exitOut(usdcOut);
        vm.revertToState(snap);
    }

    /// @dev The two marks, then every claim
    function _settle(Run memory r) internal {
        _book(r);
        _claim(r);
    }

    /// @dev The two marks, what they left, and the redeemer's claim
    function _book(Run memory r) internal {
        _markTwice();
        DataTypes.Currency memory c = meta.currency(id);
        r.terminated = c.terminated;
        r.cut = c.sLossU;
        r.standing = c.sU + c.sLossU;
        r.unbooked = _unbooked();
        r.maxDraw = meta.maxDraw();
        r.aResU = meta.aResU();
        r.lpPaid = _redeemerClaims(lp);
    }

    /// @dev The holder's remaining vFiat through claimFiat, the Guarantor's pool slice through claimBook and its
    /// vFiat through claimFiat. A claim that needs the venue after the redeemer drained the idle USDC can revert on
    /// one unit of the venue's rounding when the Vault's unreserved float is empty; the fuzz leaves the claims out
    /// for that reason
    function _claim(Run memory r) internal {
        if (!r.terminated) return;
        if (_ft().balanceOf(user) != 0) (r.holderClaim, r.holderPaid) = _claimFiat(user);
        ssAMMHook hook = _hook();
        if (hook.shares(issuer) + hook.pendingShares(issuer) != 0) {
            vm.prank(issuer);
            (, uint256 rwaOut) = keeper.claimBook(id);
            r.guarantorRwa += rwaOut;
        }
        if (_ft().balanceOf(issuer) != 0) (r.guarantorClaim, r.guarantorPaid) = _claimFiat(issuer);
    }

    /// @dev Path A, the control: nobody leaves, the marks run and everyone claims
    function _waits() internal returns (Run memory r) {
        r = _waitsBooked();
        _claim(r);
    }

    /// @dev `_waits` without the holders' and the Guarantors' claims
    function _waitsBooked() internal returns (Run memory r) {
        _book(r);
    }

    /// @dev The holder exits `bps` of its vFiat through contraction, exact-in, then the marks run
    function _exits(uint256 bps) internal returns (Run memory r) {
        r = _exitsBooked(bps);
        _claim(r);
    }

    /// @dev `_exits` without the holders' and the Guarantors' claims
    function _exitsBooked(uint256 bps) internal returns (Run memory r) {
        r.exitFt = _ft().balanceOf(user) * bps / MAX_BPS;
        r.exitPaid = _exitIn(user, r.exitFt);
        _book(r);
    }

    /// @dev The holder asks for `usdcOut` exact-out, then the marks run
    function _exitsOut(uint256 usdcOut) internal returns (Run memory r) {
        (r.exitFt, r.exitPaid) = _exitOut(usdcOut);
        _settle(r);
    }

    /// @dev The Guarantor's matured request is paid out of the pool and nothing more
    function _guarantorRemoves(Run memory r) internal {
        uint256 before = usdc.balanceOf(issuer);
        vm.prank(issuer);
        (r.guarantorFt, r.guarantorRwa) = keeper.removeLiquidity(id, 0, 0);
        r.guarantorRemoveUsdc = usdc.balanceOf(issuer) - before;
    }

    /// @dev The vFiat that removeLiquidity paid goes out through contraction
    function _guarantorContracts(Run memory r) internal {
        r.guarantorExit = _exitIn(issuer, r.guarantorFt);
    }

    /// @dev What the Guarantor's removal and contraction pay before the venue falls. Runs from a snapshot and reverts
    function _noLossGuarantorExit() internal returns (uint256 usdcOut) {
        uint256 snap = vm.snapshotState();
        Run memory r;
        _guarantorRemoves(r);
        _guarantorContracts(r);
        usdcOut = r.guarantorExit;
        vm.revertToState(snap);
    }

    function _usdc(string memory label, uint256 amount) internal {
        emit log_named_decimal_uint(label, amount, 6);
    }

    function _log(string memory tag, Run memory r) internal {
        emit log_string(tag);
        _usdc("  venue loss", windowLoss);
        _usdc("  redeemer owed", windowOwed);
        _usdc("  redeemer paid", r.lpPaid);
        _usdc("  holder exit paid", r.exitPaid);
        _usdc("  holder claimFiat paid", r.holderPaid);
        _usdc("  guarantor exit paid", r.guarantorExit);
        _usdc("  guarantor claimFiat paid", r.guarantorPaid);
        _usdc("  claims that stay (sU + sLossU)", r.standing);
        _usdc("  cut booked (sLossU)", r.cut);
        _usdc("  unbooked", r.unbooked);
        _usdc("  maxDraw", r.maxDraw);
        _usdc("  aResU", r.aResU);
    }

    /// @dev A holder who waited, and the Guarantor with it, bear the cut that the exit moved: the redeemer is whole
    function _assertSmallExit(Run memory ctrl, Run memory ex) internal view {
        assertTrue(ex.terminated, "the loss still closes the currency");
        assertLe(ex.unbooked, AYC_ROUNDING_DUST, "nothing is left unbooked");
        assertApproxEqAbs(ex.lpPaid, windowOwed, MAX_CLAIM_FRICTION, "the redeemer is paid what it was owed");
        assertApproxEqAbs(ex.maxDraw, ex.aResU, AYC_ROUNDING_DUST, "the float covers the reservation");
        assertEq(ex.aResU, windowReserved, "the reservation is never written");
        assertLt(ex.guarantorPaid, ctrl.guarantorPaid, "the Guarantors, who waited, bear a larger cut");
        assertGt(ex.exitPaid + ex.holderPaid, ctrl.holderPaid, "the exiter ends with more than the holder who waits");
    }

    /// @dev The claims that stay cannot carry the cut: the rest of it stays unbooked against the reservation
    function _assertLargeExit(Run memory ctrl, Run memory ex) internal view {
        assertTrue(ex.terminated, "the loss still closes the currency");
        assertGt(ex.unbooked, LARGE_UNBOOKED, "the cut the claims cannot carry stays unbooked");
        assertLe(ex.unbooked, ctrl.cut, "and never exceeds the cut the raise had to place");
        assertLt(ex.maxDraw, ex.aResU, "the float no longer covers the reservation");
        assertApproxEqAbs(ex.maxDraw, ex.aResU - ex.unbooked, AYC_ROUNDING_DUST, "by the unbooked loss");
        assertEq(ex.aResU, windowReserved, "the reservation is not written down");
        assertEq(ex.lpPaid, 0, "the redeemer is paid nothing");
        assertEq(vault.maxWithdraw(lp), 0, "and stays frozen");
        assertEq(ctrl.aResU, windowReserved, "the control does not write it either");
    }

    /*  a. the control  */

    /// @dev The holder waits: the raise books the whole cut on the claims, the redeemer is paid what it was owed
    /// and the holder is paid the share the cut left. This is the outcome that the exits below move away from.
    /// @dev Accepts nothing: it is the reference every other test here is read against.
    function test_control_theHolderWaitsAndTheRedeemerIsPaidWhatItWasOwed() public {
        _prepare(HOLDERS_LOSS, false);
        _fall();
        Run memory ctrl = _waits();
        _log("control: everyone waits", ctrl);

        assertTrue(ctrl.terminated, "the raise closed the currency");
        assertApproxEqAbs(ctrl.cut, HOLDERS_LOSS, CUT_ROUNDING, "the claims bear the cut");
        assertLe(ctrl.unbooked, AYC_ROUNDING_DUST, "nothing is left unbooked");
        assertApproxEqAbs(ctrl.lpPaid, windowOwed, MAX_CLAIM_FRICTION, "the redeemer is paid what it was owed");
        assertEq(ctrl.aResU, windowReserved, "the reservation stands");
        assertLt(ctrl.holderPaid, ctrl.holderClaim, "the holder bears its share of the cut");
        assertLt(ctrl.guarantorPaid, ctrl.guarantorClaim, "so do the Guarantors");
    }

    /*  b. a vFiat holder exits through contraction, exact-in  */

    /// @dev A quarter of the holder's vFiat leaves after the fall and before the mark. The exit pays what it paid
    /// before the fall, the claims that stay carry the whole cut, and the redeemer is paid in full.
    /// @dev Accepts: a holder who exits ahead of the mark is paid in full and moves its share of the cut onto the
    /// holders and Guarantors who wait. At this size the reservation is not reached.
    function test_contraction_aSmallExitIsPaidInFullAndTheRedeemerIsStillPaid() public {
        _prepare(HOLDERS_LOSS, false);
        uint256 noLoss = _noLossExit(SMALL_EXIT_BPS);
        _fall();
        uint256 snap = vm.snapshotState();
        Run memory ctrl = _waits();
        vm.revertToState(snap);
        Run memory ex = _exits(SMALL_EXIT_BPS);
        _log("small exit", ex);

        assertEq(ex.exitPaid, noLoss, "the exit reads no loss: it pays what it paid before the fall");
        _assertSmallExit(ctrl, ex);
    }

    /// @dev Nearly all of the holder's vFiat leaves. The claims that stay are the Guarantors' pool alone, which the
    /// cut takes whole; the rest of the cut stays unbooked and the redeemer is paid nothing.
    /// @dev Accepts: a large exit ahead of the mark leaves a loss unbooked against the reservation. It is bounded by
    /// the cut, and the redeemer waits until venue yield or new money fills the gap.
    function test_contraction_aLargeExitLeavesTheRestUnbookedAndTheRedeemerUnpaid() public {
        _prepare(HOLDERS_LOSS, false);
        uint256 noLoss = _noLossExit(LARGE_EXIT_BPS);
        _fall();
        uint256 snap = vm.snapshotState();
        Run memory ctrl = _waits();
        vm.revertToState(snap);
        Run memory ex = _exits(LARGE_EXIT_BPS);
        _log("large exit", ex);

        assertEq(ex.exitPaid, noLoss, "the exit reads no loss: it pays what it paid before the fall");
        assertLt(ex.guarantorPaid, ctrl.guarantorPaid, "the Guarantors, who waited, bear a larger cut");
        assertGt(ex.exitPaid + ex.holderPaid, ctrl.holderPaid, "the exiter ends with more than the holder who waits");
        _assertLargeExit(ctrl, ex);
    }

    /// @dev Every vFiat the holder has leaves. The claims that stay are the Guarantors' pool alone.
    /// @dev Accepts: the same as the large exit, at the most the holder can take out.
    function test_contraction_anExitOfEverythingLeavesTheRestUnbookedAndTheRedeemerUnpaid() public {
        _prepare(HOLDERS_LOSS, false);
        uint256 noLoss = _noLossExit(MAX_BPS);
        _fall();
        uint256 snap = vm.snapshotState();
        Run memory ctrl = _waits();
        vm.revertToState(snap);
        Run memory ex = _exits(MAX_BPS);
        _log("exit of everything", ex);

        assertEq(ex.exitPaid, noLoss, "the exit reads no loss: it pays what it paid before the fall");
        assertEq(ex.holderPaid, 0, "the holder keeps nothing to claim");
        assertLt(ex.guarantorPaid, ctrl.guarantorPaid, "the Guarantors, who waited, bear a larger cut");
        _assertLargeExit(ctrl, ex);
    }

    /*  c. the same exits, exact-out  */

    /// @dev The holder asks for 5,000 USDC out. The vFiat it spends is what the same ask cost before the fall.
    /// @dev Accepts: exact-out pays in full ahead of the mark, as exact-in does.
    function test_contraction_aSmallExactOutExitIsPaidInFullAndTheRedeemerIsStillPaid() public {
        _prepare(HOLDERS_LOSS, false);
        uint256 noLossFt = _noLossExitOut(SMALL_EXACT_OUT);
        _fall();
        uint256 snap = vm.snapshotState();
        Run memory ctrl = _waits();
        vm.revertToState(snap);
        Run memory ex = _exitsOut(SMALL_EXACT_OUT);
        _log("small exact-out exit", ex);

        assertEq(ex.exitPaid, SMALL_EXACT_OUT, "the holder is paid what it asked for");
        assertEq(ex.exitFt, noLossFt, "for the vFiat the same ask cost before the fall");
        _assertSmallExit(ctrl, ex);
    }

    /// @dev The holder asks for 18,000 USDC out, which is most of its claim.
    /// @dev Accepts: a large exact-out exit leaves the same unbooked loss as a large exact-in exit.
    function test_contraction_aLargeExactOutExitLeavesTheRestUnbookedAndTheRedeemerUnpaid() public {
        _prepare(HOLDERS_LOSS, false);
        uint256 noLossFt = _noLossExitOut(LARGE_EXACT_OUT);
        _fall();
        uint256 snap = vm.snapshotState();
        Run memory ctrl = _waits();
        vm.revertToState(snap);
        Run memory ex = _exitsOut(LARGE_EXACT_OUT);
        _log("large exact-out exit", ex);

        assertEq(ex.exitPaid, LARGE_EXACT_OUT, "the holder is paid what it asked for");
        assertEq(ex.exitFt, noLossFt, "for the vFiat the same ask cost before the fall");
        assertLt(ex.guarantorPaid, ctrl.guarantorPaid, "the Guarantors, who waited, bear a larger cut");
        _assertLargeExit(ctrl, ex);
    }

    /*  d. the Guarantor route  */

    /// @dev The Guarantor asked to remove its pool slice and the lock ran before the venue fell. After the fall,
    /// removeLiquidity pays it vFiat and rwaFiat and no USDC; the vFiat then leaves through contraction. The holder
    /// who waits bears what the Guarantor does not.
    /// @dev Accepts: a Guarantor whose request has matured exits at full value ahead of the mark. Alone it moves
    /// value from the waiting holders to itself and does not reach the reservation.
    function test_guarantor_aMaturedRequestExitsThroughRemoveLiquidityThenContraction() public {
        _prepare(HOLDERS_LOSS, true);
        uint256 noLoss = _noLossGuarantorExit();
        _fall();
        uint256 snap = vm.snapshotState();
        Run memory ctrl = _waits();
        vm.revertToState(snap);
        Run memory g;
        _guarantorRemoves(g);
        assertEq(g.guarantorRemoveUsdc, 0, "removeLiquidity pays no USDC");
        assertGt(g.guarantorFt, 0, "it pays vFiat");
        assertGt(g.guarantorRwa, 0, "and rwaFiat");
        _guarantorContracts(g);
        _settle(g);
        _log("guarantor removes then contracts", g);

        assertTrue(g.terminated, "the loss still closes the currency");
        assertEq(g.guarantorExit, noLoss, "contraction pays what it paid before the fall");
        assertEq(g.guarantorPaid, 0, "nothing of its vFiat is left to claim");
        assertGt(g.guarantorExit, ctrl.guarantorPaid, "it is paid more than it is by waiting");
        assertLt(g.holderPaid, ctrl.holderPaid, "the holder who waits bears the difference");
        assertApproxEqAbs(
            ctrl.holderPaid - g.holderPaid,
            g.guarantorExit - ctrl.guarantorPaid,
            MAX_CLAIM_FRICTION,
            "what the holder loses is what the Guarantor gains"
        );
        assertLe(g.unbooked, AYC_ROUNDING_DUST, "the claims that stay carry the cut");
        assertApproxEqAbs(g.lpPaid, windowOwed, MAX_CLAIM_FRICTION, "so the redeemer is paid what it was owed");
        assertEq(g.aResU, windowReserved, "the reservation is never written");
    }

    /// @dev A request made after the fall waits out the commitment lock. If nobody marks in that time, the
    /// Guarantor is paid and leaves through contraction at full value too.
    /// @dev Accepts: the route needs a window as long as the commitment lock. Before the lock runs the removal
    /// reverts with the unlock time.
    function test_guarantor_aRequestMadeInTheWindowCannotBeRemovedBeforeTheLockRuns() public {
        _prepare(HOLDERS_LOSS, false);
        _fall();
        uint256 held = _hook().shares(issuer);
        vm.prank(issuer);
        uint256 unlockAt = keeper.requestRemoveLiquidity(id, held);
        assertEq(unlockAt, block.timestamp + GUARANTOR_LOCK, "the lock starts at the request");

        bytes memory locked = abi.encodeWithSelector(Errors.ssAMM__CommitmentLocked.selector, unlockAt);
        vm.prank(issuer);
        vm.expectRevert(locked);
        keeper.removeLiquidity(id, 0, 0);
        vm.warp(unlockAt - 1);
        vm.prank(issuer);
        vm.expectRevert(locked);
        keeper.removeLiquidity(id, 0, 0);

        // With no mark in all that time, the lock runs and the route opens.
        vm.warp(unlockAt);
        Run memory g;
        _guarantorRemoves(g);
        _guarantorContracts(g);
        assertGt(g.guarantorFt, 0, "the removal pays once the lock has run");
        assertGt(g.guarantorExit, 0, "and contraction then pays USDC for it");
    }

    /*  e. removeLiquidity alone  */

    /// @dev The Guarantor takes its pool slice out in the window and keeps the vFiat. The cut still falls on that
    /// vFiat after the mark, and the rwaFiat is the same amount that claimBook pays after the mark.
    /// @dev Accepts: removeLiquidity by itself escapes nothing. It only changes when the Guarantor takes the
    /// rwaFiat.
    function test_removeLiquidity_withoutContractionEscapesNothing() public {
        _prepare(HOLDERS_LOSS, true);
        _fall();
        uint256 snap = vm.snapshotState();
        Run memory ctrl = _waits();
        vm.revertToState(snap);
        Run memory gw;
        _guarantorRemoves(gw);
        _settle(gw);
        _log("guarantor removes, keeps the vFiat", gw);

        assertEq(gw.guarantorRemoveUsdc, 0, "removeLiquidity pays no USDC");
        assertEq(gw.guarantorRwa, ctrl.guarantorRwa, "the rwaFiat is what claimBook pays after the mark");
        assertEq(gw.cut, ctrl.cut, "the same cut is booked");
        assertEq(gw.unbooked, ctrl.unbooked, "the same loss is left");
        assertApproxEqAbs(gw.holderPaid, ctrl.holderPaid, 1, "the holder is paid the same");
        assertApproxEqAbs(gw.guarantorPaid, ctrl.guarantorPaid, 1, "so is the Guarantor, for its vFiat");
        assertApproxEqAbs(gw.lpPaid, ctrl.lpPaid, 1, "and the redeemer");
    }

    /*  f. everyone exits  */

    /// @dev The holder exits everything and the Guarantor removes its slice and contracts it. No claim stands, so the
    /// cut lands on the reservation, less what the exits paid in fees and curve impact.
    /// @dev Accepts: when everyone exits in the window the priced redeemers bear close to the whole cut and are paid
    /// nothing. The unbooked loss is never above the cut. The share is the fixture's, at 30 bps.
    function test_everyoneExits_theUnbookedLossIsCloseToTheWholeCutAndNeverAboveIt() public {
        _prepare(HOLDERS_LOSS, true);
        _fall();
        uint256 snap = vm.snapshotState();
        Run memory ctrl = _waits();
        vm.revertToState(snap);
        Run memory hg;
        hg.exitFt = _ft().balanceOf(user);
        hg.exitPaid = _exitIn(user, hg.exitFt);
        _guarantorRemoves(hg);
        _guarantorContracts(hg);
        _settle(hg);
        _log("everyone exits", hg);

        assertTrue(hg.terminated, "the loss still closes the currency");
        assertLe(hg.standing, AYC_ROUNDING_DUST, "no claim stands");
        assertLe(hg.unbooked, ctrl.cut + CUT_ROUNDING, "the unbooked loss is never above the cut");
        assertGe(hg.unbooked, ctrl.cut * WHOLE_CUT_FLOOR_BPS / MAX_BPS, "and is close to the whole of it");
        assertLt(hg.maxDraw, hg.aResU, "the float no longer covers the reservation");
        assertEq(hg.aResU, windowReserved, "the reservation is not written down");
        assertEq(hg.lpPaid, 0, "the redeemer is paid nothing");
        assertEq(vault.maxWithdraw(lp), 0, "and stays frozen");
    }

    /*  g. the bound  */

    /// @dev What every path must satisfy, whatever share leaves and however deep the loss. The loss past the rent is
    /// what the raise had to place on the claims when nobody left: the cut it booked plus what it left unbooked
    function _assertBound(Run memory ctrl, Run memory ex, uint256 noLoss) internal view {
        uint256 pastRent = ctrl.cut + ctrl.unbooked;
        uint256 uncovered = pastRent > ex.standing ? pastRent - ex.standing : 0;
        assertTrue(ctrl.terminated && ex.terminated, "the loss closes the currency");
        assertEq(ctrl.aResU, windowReserved, "the control never writes the reservation");
        assertEq(ex.aResU, windowReserved, "nor does the path with the exit");
        assertLe(ex.unbooked, pastRent + CUT_ROUNDING, "the unbooked loss is at most the loss past the rent");
        assertLe(ex.unbooked, uncovered + CUT_ROUNDING, "and at most that loss less the claims that stay");
        assertLe(ex.exitPaid, noLoss, "the exit is paid no more than it is paid with no loss");
        assertLe(ex.holderPaid, ex.holderClaim, "a claim is paid no more than it was owed");
        assertLe(ex.guarantorPaid, ex.guarantorClaim, "for the Guarantors' claim as well");
        assertLe(ex.lpPaid, windowOwed + MAX_CLAIM_FRICTION, "and the redeemer is paid no more than it was owed");
    }

    /// @dev For any share of the holder's vFiat that leaves, and any loss from the least that closes the currency to
    /// twice the holders' whole claims, after the marks: the unbooked loss is at most the loss past the rent that
    /// the raise had to place on the claims, and at most that loss less the claims that stay (zero when the claims
    /// that stay cover it). The reservation is never written, and neither the exit nor the redeemer is paid more
    /// than it was owed. The holders' and the Guarantors' claims are left out of the fuzz (see `_claim`) and run at
    /// the edges below.
    /// @dev Accepts: the remainder of the holder-exit finding, within this bound. Figures are the fixture's, at 30 bps.
    /// forge-config: default.fuzz.runs = 20
    /// forge-config: pr.fuzz.runs = 40
    /// forge-config: ci.fuzz.runs = 80
    /// forge-config: nightly.fuzz.runs = 200
    function test_fuzz_contraction_theUnbookedLossStaysUnderTheLossPastTheRentLessTheClaimsThatStay(
        uint256 bpsSeed,
        uint256 cutSeed
    ) public {
        uint256 bps = bound(bpsSeed, 1, MAX_BPS);
        _prepare(bound(cutSeed, MIN_CUT, MAX_CUT), false);
        uint256 noLoss = _noLossExit(bps);
        _fall();
        uint256 snap = vm.snapshotState();
        Run memory ctrl = _waitsBooked();
        vm.revertToState(snap);
        Run memory ex = _exitsBooked(bps);

        _assertBound(ctrl, ex, noLoss);
    }

    /// @dev The fuzzed range's edges, run on purpose so the fuzz does not have to reach them: the least cut with the
    /// least and the whole exit, the fixture's cut with a quarter, and the deep tail (a cut of twice the claims)
    /// with the least and the whole exit. In the deep tail the bound is met with no room left: the unbooked loss
    /// plus the claims that stay is the loss past the rent.
    /// @dev Accepts: the same remainder as the fuzz, at its edges.
    function test_bound_atTheEdgesOfTheFuzzedRange() public {
        _stage(EXPAND, 0, false);
        uint256[5] memory cuts = [MIN_CUT, MIN_CUT, HOLDERS_LOSS, MAX_CUT, MAX_CUT];
        uint256[5] memory shares = [uint256(1), MAX_BPS, SMALL_EXIT_BPS, 1, MAX_BPS];
        for (uint256 i = 0; i < cuts.length; i++) {
            uint256 fresh = vm.snapshotState();
            _size(cuts[i], false);
            uint256 noLoss = _noLossExit(shares[i]);
            _fall();
            uint256 snap = vm.snapshotState();
            Run memory ctrl = _waits();
            vm.revertToState(snap);
            Run memory ex = _exits(shares[i]);
            emit log_named_uint("edge case", i);
            _log("  waits", ctrl);
            _log("  exits", ex);

            _assertBound(ctrl, ex, noLoss);
            if (cuts[i] == MAX_CUT) {
                assertGt(ctrl.unbooked, 0, "in the deep tail the loss passes every claim, waiting or not");
                uint256 pastRent = ctrl.cut + ctrl.unbooked;
                uint256 sum = ex.unbooked + ex.standing;
                assertGe(sum * MAX_BPS, pastRent * (MAX_BPS - TAIL_ROOM_BPS), "and the bound leaves under 1% of room");
            }
            vm.revertToState(fresh);
        }
    }

    /*  h. the pending state  */

    /// @dev A loss that reaches the live currency's exit equity but not the claims closes nothing and cuts nobody.
    /// A large exit in that state leaves no more unbooked than waiting does, and moves no loss onto anyone.
    /// @dev Accepts: the pending state, where exits stay open and cost nobody anything.
    function test_pending_anExitWhileTheLiveEquityCoversTheLossMovesNoLossOntoAnyone() public {
        _prepare(0, false);
        _venueLoss(windowLoss);
        uint256 snap = vm.snapshotState();
        Run memory ctrl = _waits();
        vm.revertToState(snap);
        Run memory ex = _exits(LARGE_EXIT_BPS);
        _log("pending: large exit", ex);

        assertFalse(ctrl.terminated, "the loss closes nothing");
        assertFalse(ex.terminated, "with the exit or without it");
        assertEq(ctrl.cut, 0, "nobody is cut");
        assertEq(ex.cut, 0, "with the exit or without it");
        assertLe(ex.unbooked, ctrl.unbooked, "the exit leaves no more unbooked than waiting");
        assertEq(ex.aResU, windowReserved, "the reservation is not written");
        assertEq(ex.lpPaid, 0, "the redeemer waits either way");
        assertEq(ctrl.lpPaid, 0, "the redeemer waits either way");
    }

    /// @dev The exit and the marks of the pending state, then a deeper fall of 20,000 USDC and its marks
    function _pendingThenDeeper(uint256 bps) internal returns (Run memory r) {
        if (bps != 0) {
            r.exitFt = _ft().balanceOf(user) * bps / MAX_BPS;
            r.exitPaid = _exitIn(user, r.exitFt);
        }
        _markTwice();
        _venueLoss(HOLDERS_LOSS);
        _settle(r);
    }

    /// @dev The exit is made while the loss is pending, then the venue falls further and the currency closes. The
    /// exit left before the cut existed, so the cut lands on the claims that stay.
    /// @dev Accepts: an exit made before the loss that closes the currency escapes the cut; no gate on contraction
    /// can stop it, because no loss past the live equity was there to read when it was made.
    function test_pending_anExitThenADeeperFallEscapesTheLaterCut() public {
        _prepare(0, false);
        _venueLoss(windowLoss);
        uint256 snap = vm.snapshotState();
        Run memory ctrl = _pendingThenDeeper(0);
        vm.revertToState(snap);
        Run memory ex = _pendingThenDeeper(LARGE_EXIT_BPS);
        _log("pending then deeper: waits", ctrl);
        _log("pending then deeper: large exit", ex);

        assertTrue(ctrl.terminated && ex.terminated, "the deeper fall closes the currency");
        assertLe(ctrl.unbooked, AYC_ROUNDING_DUST, "waiting: nothing is left unbooked");
        assertApproxEqAbs(ctrl.lpPaid, windowOwed, MAX_CLAIM_FRICTION, "and the redeemer is paid what it was owed");
        assertGt(ex.unbooked, LARGE_UNBOOKED, "after the exit: the cut the claims cannot carry stays unbooked");
        assertLe(ex.unbooked, HOLDERS_LOSS + CUT_ROUNDING, "never above the deeper fall");
        assertEq(ex.aResU, windowReserved, "the reservation is not written down");
        assertEq(ex.lpPaid, 0, "the redeemer is paid nothing");
    }

    /*  i. a buyer in the window  */

    /// @dev A new buyer expands after the fall and holds to the mark. Its USDC buys vFiat at the same price as
    /// before the loss, and the cut then takes its share of the claims.
    /// @dev Accepts: a buyer who enters the window bears the cut with the holders who wait. Its USDC also thins the
    /// cut on them.
    function test_expansion_aBuyerInTheWindowBearsTheCutWithTheHoldersWhoWait() public {
        _prepare(HOLDERS_LOSS, false);
        _fall();
        uint256 snap = vm.snapshotState();
        Run memory ctrl = _waits();
        vm.revertToState(snap);

        fundUSDC(address(router), BUYER_USDC);
        uint256 ftOut = router.expansion(id, BUYER_USDC, user2);
        Run memory ex;
        _settle(ex);
        (uint256 claim, uint256 fiat) = _claimOf(user2);
        uint256 expected = _paysOnTheLedger(claim);
        (, uint256 paid) = _claimFiat(user2);
        _log("buyer in the window", ex);
        _usdc("  buyer paid in", BUYER_USDC);
        _usdc("  buyer claim at the locked rate", claim);
        _usdc("  buyer paid by claimFiat", paid);
        assertGt(ftOut, 0, "the expansion is open in the window");
        assertEq(ftOut, fiat, "and the buyer holds what it bought");

        assertApproxEqAbs(paid, expected, 1, "the buyer is paid the share the cut left");
        assertLt(paid, BUYER_USDC, "so it ends with less than it paid in");
        assertLt(paid * 100, BUYER_USDC * BUYER_LOSS_FLOOR_PCT, "by more than 30% in the fixture");
        assertGt(ex.holderPaid, ctrl.holderPaid, "the holder who waited is cut less, since the buyer's claim stands");
    }

    /*  j. the window ends at the first mark  */

    /// @dev One `markYield`, from any caller, closes the currency and books the cut. The exit door is then refused
    /// and the holder claims the share the cut left.
    /// @dev Accepts: the window is open until someone marks, and anyone can.
    function test_window_oneMarkByAnyCallerClosesTheCurrencyAndRefusesTheExit() public {
        _prepare(HOLDERS_LOSS, false);
        _fall();
        vm.prank(makeAddr("anyone"));
        keeper.markYield();

        DataTypes.Currency memory c = meta.currency(id);
        assertTrue(c.terminated, "one mark closed the currency");
        assertApproxEqAbs(c.sLossU, HOLDERS_LOSS, CUT_ROUNDING, "and booked the cut");

        CoreCaller caller = new CoreCaller(Addresses.POOL_MANAGER, address(meta));
        IERC20 ft = _ft();
        uint256 held = ft.balanceOf(user);
        vm.prank(user);
        ft.transfer(address(caller), held);
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__CurrencyTerminated.selector, id));
        caller.contractIO(id, int256(SMALL_EXACT_OUT), user);

        vm.prank(address(caller));
        ft.transfer(user, held);
        (uint256 claim, uint256 paid) = _claimFiat(user);
        assertLt(paid, claim, "the holder claims the share the cut left");
    }

    /// @dev After a large exit the redeemer is frozen. A venue gain that fills the unbooked loss unfreezes it and it
    /// is paid what it was owed.
    /// @dev Accepts: the redeemer's wait ends when venue yield or new money fills the gap. The gain here is as large
    /// as the unbooked loss.
    function test_largeExit_theRedeemerIsPaidOnceAGainFillsTheGap() public {
        _prepare(HOLDERS_LOSS, false);
        _fall();
        Run memory ex = _exits(LARGE_EXIT_BPS);
        assertEq(ex.lpPaid, 0, "the redeemer is frozen after the large exit");

        _venueGain(ex.unbooked + MAX_CLAIM_FRICTION);
        assertApproxEqAbs(_redeemerClaims(lp), windowOwed, MAX_CLAIM_FRICTION, "a gain that fills the gap pays it");
    }

    /*  k. other doors in the same window  */

    /// @dev The holder sells 40% of its vFiat into the ssAMM for rwaFiat after the fall. The vFiat stays in the
    /// pool and counts in the claims, so the cut is the same; the Guarantors' pool pays the rwaFiat out.
    /// @dev Accepts: the ssAMM sale cannot reach the reservation. The rwaFiat it takes comes out of the Guarantors'
    /// slice, and the vFiat it leaves them is cut at the mark. Its value in USDC depends on the rwaFiat price, which
    /// is not tested.
    function test_ssamm_aSaleOfVfiatForRwaFiatTakesTheRwaFiatFromTheGuarantorsAndCannotReachTheReservation() public {
        _prepare(HOLDERS_LOSS, false);
        _fall();
        uint256 snap = vm.snapshotState();
        Run memory ctrl = _waits();
        vm.revertToState(snap);

        DataTypes.Currency memory c = meta.currency(id);
        SsammSeller seller = new SsammSeller(IPoolManager(Addresses.POOL_MANAGER));
        IERC20 ft = _ft();
        uint256 sale = ft.balanceOf(user) * SALE_BPS / MAX_BPS;
        vm.prank(user);
        ft.transfer(address(seller), sale);
        uint256 rwaOut = seller.sell(c.ssammKey, address(c.ft) < c.rwaFiat, address(c.ft), c.rwaFiat, sale, user);
        Run memory sold = _waits();
        _log("ssAMM sale", sold);
        emit log_named_decimal_uint("  rwaFiat the seller took (6 dp)", rwaOut, 6);
        emit log_named_decimal_uint("  rwaFiat the Guarantors took, waiting (6 dp)", ctrl.guarantorRwa, 6);
        emit log_named_decimal_uint("  rwaFiat the Guarantors took, after the sale (6 dp)", sold.guarantorRwa, 6);

        assertGt(rwaOut, 0, "the sale is open in the window and pays rwaFiat");
        assertApproxEqAbs(sold.guarantorRwa + rwaOut, ctrl.guarantorRwa, MAX_CLAIM_FRICTION, "out of the Guarantors'");
        assertGt(sold.guarantorClaim, ctrl.guarantorClaim, "who now hold the vFiat the seller gave up");
        assertLt(sold.guarantorPaid, sold.guarantorClaim, "and the cut takes its share of it");
        assertEq(sold.standing, ctrl.standing, "the claims the cut is spread over are the same");
        assertEq(sold.cut, ctrl.cut, "so the cut is the same");
        assertLe(sold.unbooked, AYC_ROUNDING_DUST, "nothing is left unbooked: the reservation is out of reach");
        assertApproxEqAbs(sold.lpPaid, windowOwed, MAX_CLAIM_FRICTION, "and the redeemer is paid what it was owed");
        assertEq(sold.aResU, windowReserved, "the reservation stands");
    }
}
