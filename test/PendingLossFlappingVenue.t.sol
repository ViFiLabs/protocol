// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {Errors} from "src/utils/Errors.sol";
import {PendingLossFixture} from "test/PendingLossWindow.t.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {CoreStateLib} from "src/lib/CoreStateLib.sol";

using CoreStateLib for MetaVifi;

/// @notice The pending-loss freeze has a time bound only while no venue that carries the loss is silent at a mark
/// inside the window. A venue silent at a mark once in each window ends the record each time, so the loss stays
/// pending and the vault stays refused with no time bound, until USDC for the remainder reaches the core or a
/// currency is closed by governance. Once the silence stops, the window closes a currency as before
contract PendingLossFlappingVenueTest is PendingLossFixture {
    // The fewest and most windows the venue flaps through: the fewest already outlast the window
    uint256 internal constant MIN_CYCLES = 4;
    uint256 internal constant MAX_CYCLES = 8;
    // The earliest a silent mark falls in a window: with the fewest windows, the flapping outlasts the window
    uint256 internal constant MIN_SILENT_OFFSET = 2 days;
    // The longest the venue answers between the silent mark and the next mark
    uint256 internal constant MAX_ANSWER_GAP = 1 days;

    function setUp() public override {
        super.setUp();
        _openNgn();
    }

    function _word(uint256 seed, uint256 index) internal pure returns (uint256) {
        return uint256(keccak256(abi.encode(seed, index)));
    }

    /// @dev Flaps the venue through `cycles` windows: it is silent at one mark inside each, then answers with the loss
    /// still standing. Returns the first record's stamp and the remainder
    function _flap(uint256 cycles, uint256 seed) internal returns (uint256 first, uint256 pending) {
        first = _leavePending();
        pending = _unbooked();
        for (uint256 i = 0; i < cycles; i++) {
            uint256 opened = meta.pendingLossSince();
            assertGt(opened, 0, "a record stands at the start of the window");

            // The venue is silent at a mark inside the window: the mark counts it at its watermark, which hides the
            // loss, and the record ends
            vm.warp(opened + bound(_word(seed, 2 * i), MIN_SILENT_OFFSET, WINDOW));
            vm.mockCallRevert(address(adapter), abi.encodeWithSelector(adapter.valuationInUSDC.selector), "");
            keeper.markYield();
            assertGt(meta.silentSince(meta.adapters(0)), 0, "the mark found the venue silent");
            assertEq(meta.pendingLossSince(), 0, "the hidden loss ended the record");
            assertFalse(meta.currency(id).terminated, "a silent mark closes nothing");

            // The venue answers again with the same loss, and the next raise opens a new record
            vm.warp(block.timestamp + bound(_word(seed, 2 * i + 1), 1, MAX_ANSWER_GAP));
            vm.clearMockedCalls();
            _impair(pending);
            keeper.markYield();
            assertEq(meta.silentSince(meta.adapters(0)), 0, "the answering mark cleared the silence");
            assertEq(meta.pendingLossSince(), block.timestamp, "a new record opened: the window starts again");
            assertFalse(meta.currency(id).terminated, "the equity covers the loss and no window ran out");
            assertFalse(_lossMarked(), "the loss is still pending");
            assertEq(_unbooked(), pending, "the same remainder stands");
            assertEq(vault.maxDeposit(depositor), 0, "the vault refuses entries");
        }
    }

    function _assertDepositRefused() internal {
        fundUSDC(depositor, 1_000e6);
        vm.startPrank(depositor);
        IERC20(Addresses.USDC).approve(address(vault), 1_000e6);
        vm.expectRevert(Errors.Vault__LossNotMarked.selector);
        vault.deposit(1_000e6, depositor);
        vm.stopPrank();
    }

    /// @dev Past the window that a single record would close in, with the currency live and the vault refused, however
    /// many windows the venue flaps through. Then each of the two ways out ends it, and with no more silence the window
    /// closes a currency. A run costs about 19 ms, so the deepest profile is capped at 25,000 runs, about 8 minutes
    /// forge-config: nightly.fuzz.runs = 25000
    function test_fuzz_pendingLoss_aVenueSilentOnceInEachWindowKeepsTheLossPendingUntilItIsPlaced(
        uint256 cyclesSeed,
        uint256 timingSeed
    ) public {
        uint256 cycles = bound(cyclesSeed, MIN_CYCLES, MAX_CYCLES);
        (uint256 first, uint256 pending) = _flap(cycles, timingSeed);

        assertGt(block.timestamp - first, WINDOW, "the loss has stood longer than one window");
        assertEq(meta.currency(id).terminated, false, "and no currency closed");
        _assertDepositRefused();

        uint256 snap = vm.snapshotState();

        // USDC for the remainder reaching the core places the loss at the next mark
        fundUSDC(address(meta), _idle() + pending);
        keeper.markYield();
        assertEq(meta.pendingLossSince(), 0, "the placed loss ended the record");
        assertFalse(meta.currency(id).terminated, "nothing closed");
        assertTrue(_lossMarked(), "the loss is booked");
        assertGt(vault.maxDeposit(depositor), 0, "the vault takes entries again");
        vm.revertToState(snap);

        // A close by governance spends the closed currency's take on the remainder
        _declare(id);
        assertTrue(meta.currency(id).terminated, "closed by governance");
        keeper.markYield();
        _assertBooked("the next mark booked the loss");
        assertGt(vault.maxDeposit(depositor), 0, "the vault takes entries again");
        vm.revertToState(snap);

        // With no further silence the last record's window closes a currency, and the next mark books the loss
        uint256 opened = meta.pendingLossSince();
        vm.warp(opened + WINDOW + 1);
        keeper.markYield();
        assertTrue(meta.currency(id).terminated, "the window closed the currency once the silence stopped");
        _assertClosedAndCovered();
        keeper.markYield();
        _assertBooked("and the next mark booked the loss");
    }
}
