// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {AYC_ROUNDING_DUST} from "src/MetaVifi.sol";
import {Addresses} from "src/utils/Addresses.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {deployableIdleOf} from "test/utils/AycViews.sol";
import {ForcedTerminationFixture} from "test/ForcedTermination.t.sol";

/// @notice The pending-loss record and the window that ends it, on the fixture whose loss the pools cannot raise
/// while the live currency's exit-value equity covers it. The record opens at the raise that leaves the remainder,
/// the window is seven days, and past it the forced termination closes currencies until the loss is booked
abstract contract PendingLossFixture is ForcedTerminationFixture {
    uint256 internal constant WINDOW = 7 days;
    // How far under the equity the loss sits, so the pulls the raise makes cannot carry it past the equity,
    // USDC (6 decimals)
    uint256 internal constant ROOM = 1_000e6;
    address internal depositor = makeAddr("depositor");

    // A forced close spends the closed currency's take on the loss: what is left is inside the float, which the next
    // mark books. The mark that closes it leaves the record ended
    function _assertClosedAndCovered() internal view {
        assertEq(meta.pendingLossSince(), 0, "the close ended the record");
        assertLe(_unbooked(), meta.aU(), "the float covers what is left");
    }

    function _assertBooked(string memory why) internal view {
        assertTrue(_lossMarked(), why);
        assertLe(_unbooked(), AYC_ROUNDING_DUST, why);
    }

    // Leaves a loss pending: a venue loss the equity covers and the pools cannot raise. Returns the record
    function _leavePending() internal returns (uint256 stamp) {
        assertEq(meta.pendingLossSince(), 0, "no record before any loss");
        _impair(_lossCeiling() - ROOM);
        keeper.markYield();
        stamp = meta.pendingLossSince();
        assertEq(stamp, block.timestamp, "the raise that left the remainder opened the record now");
        assertFalse(meta.currency(id).terminated, "the equity covers the loss");
        assertFalse(_lossMarked(), "a remainder is pending");
        assertEq(vault.maxDeposit(depositor), 0, "the vault refuses entries while it is pending");
    }

    function _declare(bytes32 cid) internal {
        address guardian = makeAddr("guardian");
        governance.grantRole(governance.GUARDIAN_ROLE(), guardian, 0);
        vm.prank(guardian);
        meta.cosignTermination(cid);
        address curator = makeAddr("curator");
        governance.grantRole(governance.CURATOR_ROLE(), curator, 0);
        vm.prank(curator);
        keeper.declareTermination(cid);
    }
}

contract PendingLossWindowTest is PendingLossFixture {
    function setUp() public override {
        super.setUp();
        _openNgn();
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    The window's boundary                   */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_window_isSevenDaysFromConfig() public view {
        assertEq(meta.pendingLossWindow(), WINDOW, "the fixture runs the committed window");
    }

    // One second before the window ends a mark closes nothing, keeps the record and leaves the vault refusing
    function test_window_oneSecondBeforeTheEndClosesNothing() public {
        uint256 stamp = _leavePending();
        vm.warp(stamp + WINDOW - 1);
        keeper.markYield();
        assertFalse(meta.currency(id).terminated, "nothing closes inside the window");
        assertEq(meta.pendingLossSince(), stamp, "the record is kept");
        assertFalse(_lossMarked(), "still pending");
        assertEq(vault.maxDeposit(depositor), 0, "still refused");
    }

    // The window is the time a loss has stood pending for longer than: at the window itself nothing closes
    function test_window_atTheEndClosesNothing() public {
        uint256 stamp = _leavePending();
        vm.warp(stamp + WINDOW);
        keeper.markYield();
        assertFalse(meta.currency(id).terminated, "a loss pending for exactly the window closes nothing");
        assertEq(meta.pendingLossSince(), stamp, "the record is kept");
        assertFalse(_lossMarked(), "still pending");
    }

    // One second past the window the mark's raise treats the close as due: the currency closes, the record ends,
    // and the next mark books the loss from the float and reopens the vault
    function test_window_oneSecondAfterTheEndClosesTheCurrencyAndTheNextMarkBooksTheLoss() public {
        uint256 stamp = _leavePending();
        vm.warp(stamp + WINDOW + 1);
        keeper.markYield();
        assertTrue(meta.currency(id).terminated, "the window closed the currency");
        _assertClosedAndCovered();

        keeper.markYield();
        _assertBooked("the next mark booked the loss");
        assertGt(vault.maxDeposit(depositor), 0, "the vault takes entries again");
    }

    // realizeForLoss is the other way into the raise and follows the same boundary
    function test_window_realizeForLossFollowsTheSameBoundary() public {
        uint256 stamp = _leavePending();
        vm.warp(stamp + WINDOW);
        keeper.realizeForLoss();
        assertFalse(meta.currency(id).terminated, "at the window nothing closes");
        assertEq(meta.pendingLossSince(), stamp, "the record is kept");

        vm.warp(stamp + WINDOW + 1);
        keeper.realizeForLoss();
        assertTrue(meta.currency(id).terminated, "past the window the raise closes");
        _assertClosedAndCovered();
        keeper.markYield();
        _assertBooked("the next mark booked the loss");
    }

    // The window runs from the first raise that found the remainder, and later marks do not restart it
    function test_window_laterMarksDoNotRestartTheClock() public {
        uint256 stamp = _leavePending();
        for (uint256 i = 1; i <= 6; i++) {
            vm.warp(stamp + i * 1 days);
            keeper.markYield();
            assertEq(meta.pendingLossSince(), stamp, "the record is not renewed by a mark");
        }
        assertFalse(meta.currency(id).terminated, "six days in, still live");
        vm.warp(stamp + WINDOW + 1);
        keeper.markYield();
        assertTrue(meta.currency(id).terminated, "closed once the window from the first raise ended");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    The record on each path                  */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    // A loss the pools raise in full is booked by the raise: no remainder, so no record
    function test_record_aRaiseThatPlacesTheWholeLossOpensNone() public {
        _impair(_vaultClaim() + meta.liquidCapacityTotal() / 2);
        keeper.markYield();
        _assertBooked("the honest raise booked the loss");
        assertEq(meta.pendingLossSince(), 0, "no record opened");
    }

    // A loss past the equity closes the currency at once and leaves no record
    function test_record_aLossPastTheEquityClosesAtOnceAndLeavesNone() public {
        _impair(_lossCeiling() + ROOM);
        keeper.markYield();
        assertTrue(meta.currency(id).terminated, "closed by the equity");
        assertEq(meta.pendingLossSince(), 0, "no record");
    }

    // realizeForLoss opens the record as the mark's escalation does
    function test_record_realizeForLossOpensIt() public {
        _impair(_lossCeiling() - ROOM);
        keeper.realizeForLoss();
        assertEq(meta.pendingLossSince(), block.timestamp, "opened at the raise");
        assertFalse(meta.currency(id).terminated, "nothing closes inside the window");
    }

    // A venue recovery ends the loss without any call to the core. The record is read at the next mark, and the
    // vault, which reads the books, already treats the loss as gone
    function test_record_aVenueRecoveryEndsItAtTheNextMark() public {
        uint256 stamp = _leavePending();
        vm.clearMockedCalls();
        assertTrue(_lossMarked(), "the vault reads the books: the loss is gone");
        assertEq(meta.pendingLossSince(), stamp, "no call has read the books yet");
        keeper.markYield();
        assertEq(meta.pendingLossSince(), 0, "the next mark ended the record");
    }

    // USDC sent to the core for the whole pending amount places the loss the same way
    function test_record_usdcSentToTheCoreEndsItAtTheNextMark() public {
        uint256 stamp = _leavePending();
        fundUSDC(address(meta), _idle() + _unbooked());
        assertTrue(_lossMarked(), "the books are backed");
        assertEq(meta.pendingLossSince(), stamp, "no call has read the books yet");
        keeper.markYield();
        assertEq(meta.pendingLossSince(), 0, "the next mark ended the record");
        assertFalse(meta.currency(id).terminated, "nothing closed");
    }

    // Fee income from trades reaches the books at the vault's share of each fee, at the next mark. Enough of it
    // places the loss, and nothing closes
    function test_record_feeIncomeThatPlacesTheLossEndsItAtTheNextMark() public {
        uint256 stamp = _leavePending();
        uint256 volume = _unbooked() * 1e18 / FEE_20_BPS * 12 / 10;
        fundUSDC(address(router), volume);
        router.expansion(id, volume, address(this));
        assertEq(meta.pendingLossSince(), stamp, "no call has read the books yet");
        keeper.markYield();
        _assertBooked("the fees placed the loss");
        assertEq(meta.pendingLossSince(), 0, "the next mark ended the record");
        assertFalse(meta.currency(id).terminated, "nothing closed");
    }

    // Closing the currency by governance spends its vault take on the remainder, which the next mark books
    function test_record_aGovernanceCloseThatCoversTheLossEndsItAtTheNextMark() public {
        uint256 stamp = _leavePending();
        _declare(id);
        assertTrue(meta.currency(id).terminated, "closed by governance");
        assertLe(_unbooked(), meta.aU(), "the take covers the loss");
        assertEq(meta.pendingLossSince(), stamp, "no call has read the books yet");
        keeper.markYield();
        _assertBooked("the next mark booked the loss");
        assertEq(meta.pendingLossSince(), 0, "the next mark ended the record");
    }

    // A remainder that is only partly placed keeps the record, and the window keeps running from it
    function test_record_aPartialPlacementKeepsItAndTheWindowKeepsRunning() public {
        uint256 stamp = _leavePending();
        uint256 pending = _unbooked();
        fundUSDC(address(meta), _idle() + pending / 2);
        vm.warp(stamp + 3 days);
        keeper.markYield();
        assertEq(meta.pendingLossSince(), stamp, "the record is kept while a loss stands");
        assertFalse(_lossMarked(), "half of it is still pending");

        vm.warp(stamp + WINDOW + 1);
        keeper.markYield();
        assertTrue(meta.currency(id).terminated, "the window ran from the first raise, not from the partial placement");
        _assertClosedAndCovered();
    }

    // The record and the books agree on the threshold: after a mark, the record is open exactly while more than the
    // claim gates' rounding allowance, two raw units for each registered currency, is unbooked. Remainders of a few
    // units are what the raise's rounding leaves
    function test_record_theThresholdIsTheClaimGatesRoundingAllowance() public {
        _leavePending();
        uint256 pending = _unbooked();
        uint256 idle = _idle();
        uint256 allowance = 2 * ids.length;
        uint256[7] memory left = [uint256(2), 3, 4, 5, 6, 10, 100];
        for (uint256 i = 0; i < left.length; i++) {
            uint256 snap = vm.snapshotState();
            fundUSDC(address(meta), idle + pending - left[i]);
            assertEq(_unbooked(), left[i], "the remainder before the mark");
            keeper.markYield();
            assertEq(meta.pendingLossSince() != 0, _unbooked() > allowance, "the record follows the allowance");
            vm.revertToState(snap);
        }
    }

    // Dust that no mark places never opens or keeps the record, so it never closes a currency: USDC sent to the core
    // leaves three raw units, every mark leaves two, and the first mark past the window closes nothing
    function test_record_dustThatNoMarkPlacesNeverClosesACurrency() public {
        uint256 stamp = _leavePending();
        uint256 pending = _unbooked();
        fundUSDC(address(meta), _idle() + pending - 3);
        for (uint256 day = 1; day <= 3; day++) {
            vm.warp(stamp + day * 1 days);
            keeper.markYield();
            assertEq(_unbooked(), 2, "two raw units stay unbooked");
            assertEq(meta.pendingLossSince(), 0, "dust opens no record");
        }
        vm.warp(stamp + WINDOW + 1);
        keeper.markYield();
        assertFalse(meta.currency(id).terminated, "dust closed nothing");
        assertEq(_unbooked(), 2, "still two raw units");
    }

    // A venue silent at a mark is counted at its watermark, which hides the loss it carries. The mark is no proof
    // that the loss is gone, so the record stays and the window keeps running from the first raise
    function test_record_aVenueSilentAtAMarkKeepsTheRecord() public {
        uint256 stamp = _leavePending();
        uint256 pending = _unbooked();
        vm.warp(stamp + 2 days);
        vm.mockCallRevert(address(adapter), abi.encodeWithSelector(adapter.valuationInUSDC.selector), "");
        keeper.markYield();
        assertGt(meta.silentSince(meta.adapters(0)), 0, "the mark found the venue silent");
        assertEq(meta.pendingLossSince(), stamp, "a silent venue does not end the record");

        // The venue answers again with the loss still standing: the old record carries on
        vm.clearMockedCalls();
        _impair(pending);
        vm.warp(stamp + 3 days);
        keeper.markYield();
        assertEq(meta.silentSince(meta.adapters(0)), 0, "the silence is over");
        assertEq(meta.pendingLossSince(), stamp, "the window did not restart");
        vm.warp(stamp + WINDOW + 1);
        keeper.markYield();
        assertTrue(meta.currency(id).terminated, "the window from the first raise closed the currency");
    }

    // A loss that was placed does not hand its age to the next one: the mark that found it gone ended the record
    function test_record_aPlacedLossDoesNotCarryItsAgeToTheNextOne() public {
        _leavePending();
        vm.warp(block.timestamp + 2 days);
        vm.clearMockedCalls();
        keeper.markYield();
        assertEq(meta.pendingLossSince(), 0, "the recovery ended the record");

        vm.warp(block.timestamp + 20 days);
        uint256 stamp = _leavePending();
        assertEq(stamp, block.timestamp, "a new record");
        keeper.markYield();
        assertFalse(meta.currency(id).terminated, "the new loss is new: nothing closes");
    }

    // The record is read at marks only. A loss that ends and a new one that begins inside one gap between marks
    // count as one: with no mark for longer than the window, the first raise after the gap treats the new loss as
    // old. The limit is stated in AUDIT_READINESS.md
    function test_record_aLossThatEndedAndReturnedInOneGapBetweenMarksKeepsTheOldRecord() public {
        uint256 stamp = _leavePending();
        vm.clearMockedCalls(); // the venue recovers; nothing reads the books
        vm.warp(stamp + WINDOW + 1 days); // no mark for longer than the window
        _impair(_lossCeiling() - ROOM); // a new loss
        keeper.markYield();
        assertTrue(meta.currency(id).terminated, "the old record counted for the new loss");
    }

    // A mark with no loss and no record leaves the word at zero
    function test_record_aMarkWithNothingPendingWritesNothing() public {
        keeper.markYield();
        assertEq(meta.pendingLossSince(), 0, "no record");
        assertEq(meta.pendingLossWindow(), WINDOW, "the window is fixed");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                A fuzz of loss, fee income and time          */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    // Whatever the loss, the fee income that places part of it and the time that passes, no mark before the window
    // ends closes a currency; the first mark past it closes one exactly while a loss still stands, and the mark
    // after that books it
    function test_fuzz_pendingLoss_noCloseBeforeTheWindowEnds(uint256 lossSeed, uint256 volumeSeed, uint256 waitSeed)
        public
    {
        uint256 lo = _vaultClaim() + meta.liquidCapacityTotal();
        uint256 hi = _lossCeiling() - _lossCeiling() / 1_000;
        if (hi <= lo + 1) return;
        _impair(bound(lossSeed, lo + 1, hi));
        keeper.markYield();
        assertFalse(meta.currency(id).terminated, "the equity covers the loss");
        uint256 stamp = meta.pendingLossSince();
        assertEq(
            stamp != 0,
            _unbooked() > 2 * ids.length,
            "the record is open exactly while a loss above the allowance is pending"
        );

        // Fee income places part of the loss, from any trade size
        uint256 volume = bound(volumeSeed, 0, 25_000e6);
        if (volume != 0) {
            fundUSDC(address(router), volume);
            router.expansion(id, volume, address(this));
        }

        // Any mark inside the window, up to and including its last second
        uint256 opened = stamp == 0 ? block.timestamp : stamp;
        vm.warp(opened + bound(waitSeed, 0, WINDOW));
        keeper.markYield();
        assertFalse(meta.currency(id).terminated, "no mark inside the window closes a currency");

        // The first mark past it
        bool stillPending = meta.pendingLossSince() != 0;
        vm.warp(opened + WINDOW + 1);
        keeper.markYield();
        if (stillPending) {
            assertTrue(meta.currency(id).terminated, "a loss still pending past the window closes the currency");
            _assertClosedAndCovered();
            keeper.markYield();
            _assertBooked("and the next mark books it");
        } else {
            assertFalse(meta.currency(id).terminated, "a placed loss closes nothing");
            assertEq(meta.pendingLossSince(), 0, "and leaves no record");
        }
    }
}

/// @notice The close is a registry-order loop: with two live currencies the first close that covers the loss ends it
contract PendingLossWindowTwoCurrenciesTest is PendingLossFixture {
    bytes32 internal second;

    function setUp() public override {
        super.setUp();
        fundUSDC(lp, PROVISION);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(vault), PROVISION);
        vault.deposit(PROVISION, lp);
        vm.stopPrank();
        id = _open("NGN");
        second = _open("NGN2");
        meta.deployIdle(meta.adapters(0), deployableIdleOf(meta));
    }

    function _vaultClaimAll() internal view returns (uint256 claim) {
        claim = meta.aU();
        for (uint256 i = 0; i < ids.length; i++) {
            DataTypes.Currency memory c = meta.currency(ids[i]);
            if (c.terminated) continue;
            claim += c.hU + c.qU + _cU(meta, ids[i]);
        }
    }

    // A loss both equities cover and the pools cannot raise stays pending inside the window, and past it the first
    // currency in the registry closes; its take covers the loss, so the second stays live
    function test_window_closesInRegistryOrderUntilTheLossIsCovered() public {
        uint256 loss = _vaultClaimAll() + meta.liquidCapacityTotal() + ROOM;
        assertLt(loss, _lossCeiling(), "both equities cover it");
        _impair(loss);
        keeper.markYield();
        uint256 stamp = meta.pendingLossSince();
        assertEq(stamp, block.timestamp, "the record opened");
        assertFalse(meta.currency(id).terminated, "the first is live");
        assertFalse(meta.currency(second).terminated, "the second is live");

        vm.warp(stamp + WINDOW);
        keeper.markYield();
        assertFalse(meta.currency(id).terminated, "at the window nothing closes");

        vm.warp(stamp + WINDOW + 1);
        keeper.markYield();
        assertTrue(meta.currency(id).terminated, "the first in the registry closes");
        assertFalse(meta.currency(second).terminated, "its take covered the loss before the second");
        _assertClosedAndCovered();

        keeper.markYield();
        _assertBooked("the next mark booked the loss");
        assertFalse(meta.currency(second).terminated, "the second stays live");
    }
}
