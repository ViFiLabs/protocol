// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC4626} from "@openzeppelin/contracts/interfaces/IERC4626.sol";
import {IRealizer} from "src/interfaces/core/IRealizer.sol";
import {Vm} from "@forge-std/Vm.sol";
import {AYC_ROUNDING_DUST} from "src/MetaVifi.sol";
import {BackingBound} from "test/BackingBound.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {deployableIdleOf} from "test/utils/AycViews.sol";
import {ForcedTerminationFixture} from "test/ForcedTermination.t.sol";
import {Errors} from "src/utils/Errors.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {SHARE_PRICE_TO_USDC} from "src/vault/VifiUSDCStorage.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {CoreStateLib} from "src/lib/CoreStateLib.sol";

using CoreStateLib for MetaVifi;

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
        assertEq(PENDING_LOSS_WINDOW, WINDOW, "the fixture runs the committed window");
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
        _impair(_vaultClaim() + lens.liquidCapacityTotal() / 2);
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

    // Puts half of what can be deployed into the currency's hub and returns the hub. Genesis leaves the hub empty, and
    // an empty hub cannot tell a write-down by what was raised from one by what was asked
    function _fundHub() internal returns (uint256 hub) {
        meta.pushToHub(id, meta.deployableFloat() / 2);
        hub = meta.currency(id).hU;
        assertGt(hub, 0, "not vacuous: the hub holds dollars before the raise");
    }

    // The raise writes the hubs down by what the pulls put in them, whether or not the pools could raise the whole
    // need: the hub ends where it started, and no currency closes
    function test_record_theRaiseWritesTheHubDownByExactlyWhatItRaised() public {
        uint256 hubBefore = _fundHub();
        _impair(_lossCeiling() - ROOM);
        (uint256 realized, uint256 unmet) = keeper.realizeForLoss();
        assertGt(realized, 0, "not vacuous: the pools raised something");
        assertGt(unmet, 0, "and not vacuous: they could not raise the whole need");
        assertEq(meta.currency(id).hU, hubBefore, "the hub took in what was raised and gave it all back");
        assertFalse(meta.currency(id).terminated, "nothing closed");
    }

    // Whatever the loss the equity covers, the hub ends where it started
    function test_fuzz_record_theRaiseWritesTheHubDownByExactlyWhatItRaised(uint256 lossSeed) public {
        uint256 hubBefore = _fundHub();
        // A loss of one raw unit rounds to nothing in the pools, so the fuzz starts at one dollar past the claim
        uint256 lo = _vaultClaim() + 1e6;
        uint256 hi = _lossCeiling() - _lossCeiling() / 1_000;
        if (hi <= lo) return;
        _impair(bound(lossSeed, lo, hi));
        (uint256 realized,) = keeper.realizeForLoss();
        assertGt(realized, 0, "something was raised");
        assertFalse(meta.currency(id).terminated, "the equity covers the loss");
        assertEq(meta.currency(id).hU, hubBefore, "and the hub took in what was raised and gave it all back");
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
    // leaves two raw units, which is the allowance, every mark leaves the same two, and the first mark past the
    // window closes nothing
    function test_record_dustThatNoMarkPlacesNeverClosesACurrency() public {
        uint256 stamp = _leavePending();
        uint256 pending = _unbooked();
        fundUSDC(address(meta), _idle() + pending - 2);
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

    // The limit that remains: a venue silent at a mark is counted at its watermark, which hides the loss it carries,
    // so that mark ends the record. When the venue answers with the loss still standing, the next raise opens a new
    // record and the window starts again. Stated in AUDIT_READINESS.md
    function test_record_aVenueSilentAtAMarkHidesTheLossAndRestartsTheWindow() public {
        uint256 stamp = _leavePending();
        uint256 pending = _unbooked();
        vm.warp(stamp + 2 days);
        vm.mockCallRevert(address(adapter), abi.encodeWithSelector(adapter.valuationInUSDC.selector), "");
        keeper.markYield();
        assertGt(meta.silentSince(meta.adapters(0)), 0, "the mark found the venue silent");
        assertEq(meta.pendingLossSince(), 0, "the hidden loss ended the record");

        vm.clearMockedCalls();
        _impair(pending);
        vm.warp(stamp + 3 days);
        keeper.markYield();
        assertEq(meta.pendingLossSince(), block.timestamp, "a new record opened, and the window starts again");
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

    // A venue silent at a mark is written down by the Curator, the write-down's raise leaves a remainder, and the venue
    // then answers at the written-down value. No venue sits below its watermark, so the mark's loss branch sees
    // nothing. Returns the record
    function _writeDownRemainderWithTheVenueBackAtTheWatermark() internal returns (uint256 since) {
        since = _writeDownTo(_lossCeiling() - ROOM);
        assertGt(since, 0, "the write-down's raise left a remainder");
        assertFalse(meta.currency(id).terminated, "the equity covers it");
    }

    // The silent venue is written down so that the books exceed the backing by target, and then answers at the
    // written-down value. Returns the record, zero when the write-down closed the currency
    function _writeDownTo(uint256 target) internal returns (uint256 since) {
        uint256 w = BackingBound.mU(meta, ids) - _idle() - target;
        vm.mockCallRevert(address(adapter), abi.encodeWithSelector(adapter.valuationInUSDC.selector), "");
        keeper.markYield();
        uint256 silentAt = meta.silentSince(address(adapter));
        assertGt(silentAt, 0, "the mark stamped the venue silent");
        vm.warp(silentAt + 6 days);
        keeper.writeDown(address(adapter), w, bytes32("evidence"));
        since = meta.pendingLossSince();

        vm.clearMockedCalls();
        vm.mockCall(address(adapter.vault()), abi.encodeWithSelector(IERC4626.previewRedeem.selector), abi.encode(w));
        vm.warp(silentAt + 6 days + 1 hours);
    }

    // A mark that finds no shortfall still reads the books while a record is open: the remainder past the vault claim
    // keeps the record and goes to the raise, which closes the currency once the window has run
    function test_record_aWriteDownRemainderKeepsTheRecordThroughAnAnsweringMarkAndClosesPastTheWindow() public {
        uint256 since = _writeDownRemainderWithTheVenueBackAtTheWatermark();
        keeper.markYield();
        assertGt(_unbooked(), 2 * ids.length, "the remainder stands");
        assertEq(meta.pendingLossSince(), since, "a mark that books nothing does not end the record");

        vm.warp(since + WINDOW);
        keeper.markYield();
        assertFalse(meta.currency(id).terminated, "at the window nothing closes");
        vm.warp(since + WINDOW + 1);
        keeper.markYield();
        assertTrue(meta.currency(id).terminated, "past the window the mark closes the currency");
    }

    // A remainder that a close has put inside the vault claim, on a venue that no mark sees below its watermark, is
    // booked against the claim by the next mark, and the record ends
    function test_record_aCoveredLossThatNoMarkSeesIsBookedAgainstTheVaultClaim() public {
        uint256 since = _writeDownRemainderWithTheVenueBackAtTheWatermark();
        keeper.markYield();
        assertEq(meta.pendingLossSince(), since, "the record stands");
        _declare(id);
        assertLe(_unbooked(), meta.aU(), "the take covers the loss");
        assertGt(_unbooked(), 2 * ids.length, "and it is still unbooked");
        keeper.markYield();
        _assertBooked("the mark booked it against the claim");
        assertEq(meta.pendingLossSince(), 0, "the record ended");
    }

    // The normal end of the write-down path: the window closes the currency, the take covers the remainder inside the
    // float's claim, and the venue sits at its watermark, so no mark sees a venue below it. A later mark must still
    // read the books and book the covered loss, or the vault stays refused for good
    function test_record_afterAWindowCloseInTheWriteDownFlowTheNextMarkBooksTheLoss() public {
        uint256 since = _writeDownRemainderWithTheVenueBackAtTheWatermark();
        vm.warp(since + WINDOW + 1);
        keeper.markYield();
        assertTrue(meta.currency(id).terminated, "the window closed the currency");
        assertEq(meta.pendingLossSince(), 0, "the close ended the record");
        assertGt(_unbooked(), 2 * ids.length, "the covered loss is still unbooked");

        keeper.markYield();
        _assertBooked("the next mark booked the covered loss");
        assertGt(vault.maxDeposit(depositor), 0, "the vault takes entries again");
    }

    // The same end without the window: a write-down past the equity closes the currency inside the call, and the
    // marks after it book the loss that the take covers
    function test_record_anEquityCloseFromAWriteDownIsBookedByTheNextMark() public {
        _writeDownTo(_lossCeiling() + ROOM);
        assertTrue(meta.currency(id).terminated, "closed by the equity");
        vm.warp(block.timestamp + 1 hours);
        keeper.markYield();
        _assertBooked("the mark booked the covered loss");
    }

    // Dust at or under the allowance is not booked: a mark that finds no shortfall and at most two raw units
    // unplaced for the registered currency leaves the books alone
    function test_record_dustAtOrUnderTheAllowanceIsNotBookedByAMark() public {
        _writeDownRemainderWithTheVenueBackAtTheWatermark();
        _declare(id); // the take puts a float behind the loss, so booking the dust would be visible
        assertGt(meta.aU(), 2 * ids.length, "a float stands behind the loss");
        fundUSDC(address(meta), _idle() + _unbooked() - 2 * ids.length);
        assertEq(_unbooked(), 2 * ids.length, "the allowance is left");
        uint256 booked = BackingBound.mU(meta, ids);
        uint256 float = meta.aU();
        keeper.markYield();
        assertEq(BackingBound.mU(meta, ids), booked, "nothing was booked");
        assertEq(meta.aU(), float, "the float is untouched");
        assertEq(meta.pendingLossSince(), 0, "the record ended");
    }

    // A priced redemption holds float in reserve, and the reservation is not part of the vault's claim. A remainder
    // past the unreserved claim but under claim plus reservation must go to the raise, not be booked against a claim
    // that does not hold it: counting the reservation would make the mark revert Core__FrictionExceedsFloat
    function test_record_aRemainderPastTheUnreservedClaimGoesToTheRaiseWhileARedemptionIsReserved() public {
        uint256 queued = vault.balanceOf(lp) / 20;
        vm.prank(lp);
        vault.requestRedeem(queued, lp, lp);
        (, uint64 eligible,,,,) = vault.epochAt(1);
        vm.warp(eligible);
        vault.fulfillEpoch();
        vault.fund();
        uint256 reserved = meta.aResU();
        assertGt(reserved, 0, "a priced redemption holds float in reserve");

        uint256 since = _writeDownRemainderWithTheVenueBackAtTheWatermark();
        uint256 remainder = _unbooked();
        assertGt(remainder, 2 * ids.length, "the remainder is above the allowance");
        assertLe(remainder, reserved, "and under the reservation, so inside claim plus reservation");

        keeper.markYield();
        assertEq(meta.pendingLossSince(), since, "the mark kept the record and raised");
        assertEq(meta.aResU(), reserved, "the reservation is untouched");

        vm.warp(since + WINDOW + 1);
        keeper.markYield();
        assertTrue(meta.currency(id).terminated, "past the window the mark closes the currency");
        assertEq(meta.aResU(), reserved, "the reservation is still untouched");
    }

    // The loss is placed and a venue then reads silent at a mark. The silence does not keep the record: a fresh loss
    // by a write-down later is a new loss with a window of its own
    function test_record_aPlacedLossKeepsNoRecordThroughASilentVenue() public {
        uint256 stamp = _leavePending();
        fundUSDC(address(meta), _idle() + _unbooked());
        vm.warp(stamp + 1 hours);
        vm.mockCallRevert(address(adapter), abi.encodeWithSelector(adapter.valuationInUSDC.selector), "");
        keeper.markYield();
        uint256 silentAt = meta.silentSince(address(adapter));
        assertGt(silentAt, 0, "the venue is stamped silent");
        assertEq(meta.pendingLossSince(), 0, "the placed loss left no record");

        vm.warp(stamp + 8 days);
        assertGe(block.timestamp, silentAt + 6 days, "a write-down is open");
        keeper.writeDown(address(adapter), meta.aycMarked(address(adapter)) - 1_000e6, bytes32("fresh"));
        assertFalse(meta.currency(id).terminated, "a fresh loss closed nothing through a stale record");
    }

    // A mark with no loss and no record leaves the word at zero
    function test_record_aMarkWithNothingPendingWritesNothing() public {
        keeper.markYield();
        assertEq(meta.pendingLossSince(), 0, "no record");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*          A lapsed record and the loss past the claim         */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    // An expansion puts its fee into the vault's claim, so the claim is no longer empty
    function _fillTheVaultClaim() internal {
        uint256 volume = 25_000e6;
        fundUSDC(address(router), volume);
        router.expansion(id, volume, address(this));
    }

    // An open record whose venue then reads the vault claim plus need, so that need is the loss past the claim.
    // Returns the record
    function _openRecordWithNeedPastTheClaim(uint256 need) internal returns (uint256 stamp) {
        stamp = _leavePending();
        _fillTheVaultClaim();
        uint256 claim = _vaultClaim();
        assertGt(claim, 0, "the vault claim is not empty");
        _impair(claim + need);
        assertEq(_unbooked() - claim, need, "need is the loss past the vault claim");
    }

    // The write-down flow: the record a Curator write-down opened stands while the venue answers at its watermark,
    // and USDC reaching the core leaves need past the vault claim. No call has read the books since. Returns the record
    function _writeDownRecordWithNeedPastTheClaim(uint256 need) internal returns (uint256 since) {
        since = _writeDownRemainderWithTheVenueBackAtTheWatermark();
        _fillTheVaultClaim();
        uint256 claim = _vaultClaim();
        assertGt(claim, 0, "the vault claim is not empty");
        fundUSDC(address(meta), _idle() + _unbooked() - claim - need);
        assertEq(_unbooked() - claim, need, "need is the loss past the vault claim");
        assertEq(meta.pendingLossSince(), since, "no call has read the books, so the record stands");
    }

    // One second past the window, through the permissionless raise or through the keeper's ordinary mark
    function _lapseWithNeed(uint256 need, bool viaMark) internal {
        if (viaMark) {
            uint256 since = _writeDownRecordWithNeedPastTheClaim(need);
            vm.warp(since + WINDOW + 1);
            keeper.markYield();
        } else {
            uint256 stamp = _openRecordWithNeedPastTheClaim(need);
            vm.warp(stamp + WINDOW + 1);
            keeper.realizeForLoss();
        }
    }

    function _assertDustClosesNothing() internal view {
        assertFalse(meta.currency(id).terminated, "dust past the vault claim closes nothing");
        assertEq(meta.pendingLossSince(), 0, "and the dust ends the record");
    }

    function test_lapse_realizeForLoss_aLossOfOneUnitPastTheVaultClaimClosesNothing() public {
        _lapseWithNeed(1, false);
        _assertDustClosesNothing();
    }

    function test_lapse_realizeForLoss_aLossOfTheAllowancePastTheVaultClaimClosesNothing() public {
        _lapseWithNeed(2 * ids.length, false);
        _assertDustClosesNothing();
    }

    function test_lapse_realizeForLoss_aLossAboveTheAllowancePastTheVaultClaimStillCloses() public {
        _lapseWithNeed(2 * ids.length + 1, false);
        assertTrue(meta.currency(id).terminated, "a loss past the allowance closes at the lapse");
        _assertClosedAndCovered();
    }

    function test_lapse_realizeForLoss_aLargeLossPastTheVaultClaimStillCloses() public {
        _lapseWithNeed(ROOM, false);
        assertTrue(meta.currency(id).terminated, "a loss past the allowance closes at the lapse");
        _assertClosedAndCovered();
    }

    function test_lapse_markYield_aLossOfOneUnitPastTheVaultClaimClosesNothing() public {
        _lapseWithNeed(1, true);
        _assertDustClosesNothing();
    }

    function test_lapse_markYield_aLossOfTheAllowancePastTheVaultClaimClosesNothing() public {
        _lapseWithNeed(2 * ids.length, true);
        _assertDustClosesNothing();
    }

    function test_lapse_markYield_aLossAboveTheAllowancePastTheVaultClaimStillCloses() public {
        _lapseWithNeed(2 * ids.length + 1, true);
        assertTrue(meta.currency(id).terminated, "a loss past the allowance closes at the lapse");
        _assertClosedAndCovered();
    }

    function test_lapse_markYield_aLargeLossPastTheVaultClaimStillCloses() public {
        _lapseWithNeed(ROOM, true);
        assertTrue(meta.currency(id).terminated, "a loss past the allowance closes at the lapse");
        _assertClosedAndCovered();
    }

    // Controls: a loss inside the vault claim closes nothing at the lapse. The raise refuses to run for it, and the
    // mark books it against the claim and ends the record
    function test_lapse_realizeForLoss_aLossInsideTheVaultClaimIsRefused() public {
        uint256 stamp = _openRecordWithNeedPastTheClaim(0);
        vm.warp(stamp + WINDOW + 1);
        vm.expectRevert(
            abi.encodeWithSelector(Errors.Core__ForcedRealizationNotRequired.selector, _unbooked(), _vaultClaim())
        );
        keeper.realizeForLoss();
        assertFalse(meta.currency(id).terminated, "nothing closes");
    }

    function test_lapse_markYield_aLossInsideTheVaultClaimClosesNothing() public {
        _lapseWithNeed(0, true);
        _assertDustClosesNothing();
    }

    // Control: at the end of the window a loss above the allowance closes nothing either, on both paths
    function test_lapse_realizeForLoss_aLossAboveTheAllowanceAtTheEndOfTheWindowClosesNothing() public {
        uint256 stamp = _openRecordWithNeedPastTheClaim(2 * ids.length + 1);
        vm.warp(stamp + WINDOW);
        keeper.realizeForLoss();
        assertFalse(meta.currency(id).terminated, "nothing closes at the window");
        assertEq(meta.pendingLossSince(), stamp, "the record is kept");
    }

    function test_lapse_markYield_aLossAboveTheAllowanceAtTheEndOfTheWindowClosesNothing() public {
        uint256 since = _writeDownRecordWithNeedPastTheClaim(2 * ids.length + 1);
        vm.warp(since + WINDOW);
        keeper.markYield();
        assertFalse(meta.currency(id).terminated, "nothing closes at the window");
        assertEq(meta.pendingLossSince(), since, "the record is kept");
    }

    // Around the allowance, on both paths: the lapse closes exactly when the loss past the vault claim is above two
    // raw units for each registered currency
    /// @dev Unoptimized, 1,000 runs took 5.58 seconds, so the default profile is capped at 10.
    /// forge-config: default.fuzz.runs = 10
    function test_fuzz_lapse_closesExactlyWhenTheLossPastTheVaultClaimPassesTheAllowance(uint256 needSeed, bool viaMark)
        public
    {
        uint256 allowance = 2 * ids.length;
        uint256 need = bound(needSeed, 1, allowance + 3);
        _lapseWithNeed(need, viaMark);
        assertEq(meta.currency(id).terminated, need > allowance, "the close follows the allowance");
        if (need <= allowance) assertEq(meta.pendingLossSince(), 0, "dust ends the record");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                The one-mark lag after a close               */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    // A mark that raises places only the part of the loss past the vault claim. Here the window's close does it: the
    // record ends and the closed currency's take puts the rest of the loss inside the float, where it stays unbooked
    // until the next mark. Leaves the vault in that lag
    function _leaveTheLagAfterTheWindowClose() internal {
        uint256 stamp = _leavePending();
        vm.warp(stamp + WINDOW + 1);
        keeper.markYield();
        assertTrue(meta.currency(id).terminated, "the window closed the currency");
        _assertClosedAndCovered();
        assertGt(_unbooked(), AYC_ROUNDING_DUST, "the books exceed the backing");
        assertFalse(_lossMarked(), "the vault reads the books, so the loss reads as unmarked");
    }

    // Between the raising mark and the next one no epoch is priced and no deposit is taken, although no record stands.
    // A caller with no role runs the next mark, which books the rest at a lower share price, and the epoch is then
    // struck at that price
    function test_record_theLagAfterACloseRefusesPricingAndDepositsUntilAnyoneMarks() public {
        uint256 queued = vault.balanceOf(lp) / 5;
        vm.prank(lp);
        vault.requestRedeem(queued, lp, lp);
        _leaveTheLagAfterTheWindowClose();
        assertEq(meta.pendingLossSince(), 0, "no record stands in the lag");
        uint256 lagPrice = vault.sharePrice();

        (, uint64 eligible,,,,) = vault.epochAt(1);
        assertGe(block.timestamp, eligible, "the epoch is eligible, so only the books refuse it");
        vm.expectRevert(Errors.Vault__LossNotMarked.selector);
        vault.fulfillEpoch();

        assertEq(vault.maxDeposit(depositor), 0, "the vault takes no deposit");
        fundUSDC(depositor, 1_000e6);
        vm.startPrank(depositor);
        IERC20(Addresses.USDC).approve(address(vault), 1_000e6);
        vm.expectRevert(Errors.Vault__LossNotMarked.selector);
        vault.deposit(1_000e6, depositor);
        vm.stopPrank();

        vm.prank(makeAddr("anyone"));
        keeper.markYield();
        _assertBooked("the next mark booked the rest");
        uint256 markedPrice = vault.sharePrice();
        assertLt(markedPrice, lagPrice, "the share price read high by the part the mark booked");
        assertGt(vault.maxDeposit(depositor), 0, "the vault takes entries again");

        vault.fulfillEpoch();
        (,, uint256 shares, uint256 strikePrice, uint256 obligation,) = vault.epochAt(1);
        assertEq(shares, queued, "the epoch holds the queued shares");
        assertApproxEqAbs(strikePrice, markedPrice, 1, "the epoch is struck at the price after the mark");
        assertApproxEqAbs(
            obligation, Math.mulDiv(queued, markedPrice, SHARE_PRICE_TO_USDC), 1, "and owes the post-mark amount"
        );
    }

    // An epoch struck and funded before the loss is paid exactly its struck obligation, whether it is claimed inside
    // the lag or after the next mark: the mark does not move what it was struck at
    function test_record_anEpochStruckBeforeTheLossIsPaidItsStruckObligationInTheLagOrAfterIt() public {
        uint256 early = vault.balanceOf(lp) / 20;
        vm.prank(lp);
        vault.requestRedeem(early, lp, lp);
        (, uint64 eligible,,,,) = vault.epochAt(1);
        vm.warp(eligible);
        vault.fulfillEpoch();
        vault.fund();
        (,,,, uint256 obligation, uint256 paid) = vault.epochAt(1);
        assertGt(obligation, 0, "the epoch owes something");
        assertEq(paid, obligation, "and is funded in full");

        _leaveTheLagAfterTheWindowClose();
        assertEq(vault.maxRedeem(lp), early, "the float holds the struck claim, so it is payable in the lag");

        // Claimed inside the lag
        uint256 snap = vm.snapshotState();
        uint256 before = IERC20(Addresses.USDC).balanceOf(lp);
        vm.prank(lp);
        assertEq(vault.redeem(early, lp, lp), obligation, "the lag claim pays the struck obligation");
        assertEq(IERC20(Addresses.USDC).balanceOf(lp) - before, obligation, "and that much arrives");
        vm.revertToState(snap);

        // Claimed after the next mark
        keeper.markYield();
        _assertBooked("the next mark booked the rest");
        assertEq(vault.maxRedeem(lp), early, "the whole struck claim is payable");
        before = IERC20(Addresses.USDC).balanceOf(lp);
        vm.prank(lp);
        assertEq(vault.redeem(early, lp, lp), obligation, "the claim after the mark pays the struck obligation");
        assertEq(IERC20(Addresses.USDC).balanceOf(lp) - before, obligation, "and that much arrives");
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
        uint256 lo = _vaultClaim() + lens.liquidCapacityTotal();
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
        uint256 loss = _vaultClaimAll() + lens.liquidCapacityTotal() + ROOM;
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

    // The loss, a mark that opens the record and the first mark past the window, then whether the second currency
    // closed and the loss that stands past the vault claim of the currencies still live
    function _lapseWithLoss(uint256 loss) internal returns (bool secondClosed, uint256 remainder) {
        uint256 snap = vm.snapshotState();
        _impair(loss);
        keeper.markYield();
        uint256 stamp = meta.pendingLossSince();
        assertGt(stamp, 0, "the record opened");
        vm.warp(stamp + WINDOW + 1);
        keeper.markYield();
        assertTrue(meta.currency(id).terminated, "the first in the registry closed");
        secondClosed = meta.currency(second).terminated;
        uint256 claim = _vaultClaimAll();
        remainder = _unbooked() > claim ? _unbooked() - claim : 0;
        vm.revertToState(snap);
    }

    // The largest loss at which the lapse closes the first currency only, found by bisecting between a loss that
    // the first close covers and the combined equity
    function _largestLossThatClosesOnlyTheFirst() internal returns (uint256 lo) {
        lo = _vaultClaimAll() + lens.liquidCapacityTotal() + ROOM;
        uint256 hi = _lossCeiling();
        (bool closedLo,) = _lapseWithLoss(lo);
        assertFalse(closedLo, "the lower loss closes only the first");
        (bool closedHi,) = _lapseWithLoss(hi);
        assertTrue(closedHi, "the upper loss closes the second as well");
        while (hi - lo > 1) {
            uint256 mid = (lo + hi) / 2;
            (bool closed,) = _lapseWithLoss(mid);
            if (closed) hi = mid;
            else lo = mid;
        }
    }

    // A remainder that the first close leaves past the vault claim, of no more than the claim gates' rounding
    // allowance, closes no second currency and stays unbooked; one unit above the allowance closes the second
    function test_window_aRemainderWithinTheAllowanceAfterTheFirstCloseClosesNoSecondCurrency() public {
        uint256 edge = _largestLossThatClosesOnlyTheFirst();
        uint256 allowance = 2 * ids.length;
        for (uint256 j = 0; j < allowance; j++) {
            (bool closed, uint256 remainder) = _lapseWithLoss(edge - j);
            assertFalse(closed, "dust left by the first close closes no second currency");
            assertEq(remainder, allowance - j, "the remainder is the dust the first close left");
        }
        (bool closedPast,) = _lapseWithLoss(edge + 1);
        assertTrue(closedPast, "a remainder past the allowance closes the second");
    }
}

/// @notice A lapsed record over dust past the vault claim, on a currency whose Guarantors hold rent. A close that is
/// due for a loss within the claim gates' rounding allowance would write that dust off the rent, so the rent is
/// the book that shows whether the lapse decided on the loss past the claim or on the gross loss
contract PendingLossWindowRentTest is PendingLossFixture {
    function setUp() public override {
        super.setUp();
        _openNgn();
        // Half of each fee goes to the Guarantors as rent
        meta.setAlphaBps(id, 5_000);
    }

    // An open record whose venue then reads the vault claim plus need. The expansion puts the fee into the claim and
    // the rent book. Returns the record
    function _openRecordWithNeedPastTheClaim(uint256 need) internal returns (uint256 stamp) {
        stamp = _leavePending();
        uint256 volume = 25_000e6;
        fundUSDC(address(router), volume);
        router.expansion(id, volume, address(this));
        uint256 claim = _vaultClaim();
        _impair(claim + need);
        assertEq(_unbooked() - claim, need, "need is the loss past the vault claim");
    }

    function _countRentWrittenDown(Vm.Log[] memory logs) internal pure returns (uint256 n) {
        for (uint256 i = 0; i < logs.length; i++) {
            if (logs[i].topics[0] == IRealizer.RentWrittenDown.selector) n++;
        }
    }

    function _lapseKeepsTheRent(uint256 need) internal {
        uint256 stamp = _openRecordWithNeedPastTheClaim(need);
        DataTypes.Currency memory before = meta.currency(id);
        assertGt(before.bU, 0, "the Guarantors hold rent");
        vm.warp(stamp + WINDOW + 1);
        vm.recordLogs();
        keeper.realizeForLoss();
        Vm.Log[] memory logs = vm.getRecordedLogs();
        DataTypes.Currency memory afterLapse = meta.currency(id);
        assertFalse(afterLapse.terminated, "dust closes nothing");
        assertEq(meta.pendingLossSince(), 0, "and the dust ends the record");
        assertEq(afterLapse.bU, before.bU, "none of it is written off the rent");
        assertEq(afterLapse.bLossU, before.bLossU, "and none of it is booked as lost rent");
        assertEq(_countRentWrittenDown(logs), 0, "and no rent write-down is announced");
    }

    function test_lapse_realizeForLoss_aLossOfOneUnitPastTheVaultClaimWritesNothingOffTheRent() public {
        _lapseKeepsTheRent(1);
    }

    function test_lapse_realizeForLoss_aLossOfTheAllowancePastTheVaultClaimWritesNothingOffTheRent() public {
        _lapseKeepsTheRent(2 * ids.length);
    }

    // Control: one unit above the allowance the lapse closes the currency
    function test_lapse_realizeForLoss_aLossAboveTheAllowanceWithRentStillCloses() public {
        uint256 stamp = _openRecordWithNeedPastTheClaim(2 * ids.length + 1);
        vm.warp(stamp + WINDOW + 1);
        keeper.realizeForLoss();
        assertTrue(meta.currency(id).terminated, "a loss past the allowance closes at the lapse");
    }
}
