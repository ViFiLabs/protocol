// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {Vm} from "@forge-std/Vm.sol";
import {IViFiCore} from "src/interfaces/IViFiCore.sol";
import {IOracleGate} from "src/interfaces/IOracleGate.sol";
import {Errors} from "src/utils/Errors.sol";
import {MockOracleGate} from "src/mocks/MockOracleGate.sol";
import {LockHarness} from "test/utils/LockHarness.sol";
import {CoreStateDiff} from "test/utils/CoreStateDiff.sol";
import {MalformedOracleGate, ReentrantOracleGate, RevertingOracleGate} from "test/utils/OracleGateMocks.sol";

/// @notice P3 state-machine, direct-door, and raw-storage conservation suite.
contract ViFiCorePokeTest is Test {
    bytes32 internal constant CCY = keccak256("POKE.v1");
    address internal constant PROXY = address(0xBEEF);
    address internal constant SILENT_GATE = address(0xD00D);
    uint256 internal constant OLD_RATE = 18e18;
    uint64 internal constant STALE_AFTER = 1 days;

    LockHarness internal core;
    MockOracleGate internal gate;

    function setUp() public {
        core = new LockHarness(address(0xA0));
        gate = new MockOracleGate();
        core.seedCurrency(CCY, PROXY);
        core.seedOracle(CCY, address(gate), OLD_RATE, uint64(block.timestamp), STALE_AFTER);
    }

    function _state() internal view returns (uint256 rate, uint64 acceptedAt, uint64 staleAfter) {
        return core.oracleState(CCY);
    }

    function test_poke_acceptsWritesAcceptanceTimeAndEmits() public {
        uint256 newRate = 19e18;
        vm.warp(block.timestamp + 1);
        gate.setNextRate(newRate);

        vm.expectEmit(address(core));
        emit IViFiCore.Poked(CCY, newRate);
        core.poke(CCY);

        (uint256 rate, uint64 acceptedAt, uint64 staleAfter) = _state();
        assertEq(rate, newRate);
        assertEq(acceptedAt, uint64(block.timestamp));
        assertEq(staleAfter, STALE_AFTER, "threshold unchanged");
        assertFalse(core.isUnlocked(), "direct door closed");
    }

    function test_poke_rejectionHoldsLastWithoutEventOrPersistentWrite() public {
        gate.setVerdict(false, IOracleGate.RejectReason.NO_PRINT);
        CoreStateDiff.Snapshot memory before_ = CoreStateDiff.snapshot(vm, address(core), CCY);
        vm.recordLogs();

        core.poke(CCY);

        Vm.Log[] memory logs = vm.getRecordedLogs();
        CoreStateDiff.Snapshot memory after_ = CoreStateDiff.snapshot(vm, address(core), CCY);
        assertEq(logs.length, 0, "no rejection event");
        assertTrue(CoreStateDiff.identical(before_, after_), "hold-last has no write");
        assertFalse(core.isUnlocked(), "direct door closed");
    }

    function test_poke_acceptOnlyChangesOracleFieldsInRawStorage() public {
        vm.warp(block.timestamp + 1);
        gate.setNextRate(21e18);
        CoreStateDiff.Snapshot memory before_ = CoreStateDiff.snapshot(vm, address(core), CCY);

        core.poke(CCY);

        CoreStateDiff.Snapshot memory after_ = CoreStateDiff.snapshot(vm, address(core), CCY);
        assertTrue(CoreStateDiff.onlyOracleFieldsChanged(before_, after_), "P3 moves only repricing fields");
        assertTrue(before_.vfe[14] != after_.vfe[14], "oR changed");
        assertTrue(before_.vfe[15] != after_.vfe[15], "acceptance time changed");
    }

    function test_poke_secondAcceptanceOverwritesStoredRate() public {
        gate.setNextRate(19e18);
        core.poke(CCY);
        vm.warp(block.timestamp + 1);
        gate.setNextRate(20e18);
        core.poke(CCY);

        (uint256 rate, uint64 acceptedAt,) = _state();
        assertEq(rate, 20e18);
        assertEq(acceptedAt, uint64(block.timestamp));
    }

    function test_poke_gateRevertHoldsLastAndClosesLock() public {
        RevertingOracleGate bad = new RevertingOracleGate();
        core.seedOracleGate(CCY, address(bad));
        CoreStateDiff.Snapshot memory before_ = CoreStateDiff.snapshot(vm, address(core), CCY);

        core.poke(CCY);

        assertTrue(CoreStateDiff.identical(before_, CoreStateDiff.snapshot(vm, address(core), CCY)));
        assertFalse(core.isUnlocked(), "lock closes after caught gate failure");
    }

    function test_poke_silentGateHoldsLast() public {
        core.seedOracleGate(CCY, SILENT_GATE);
        CoreStateDiff.Snapshot memory before_ = CoreStateDiff.snapshot(vm, address(core), CCY);

        core.poke(CCY);

        assertTrue(CoreStateDiff.identical(before_, CoreStateDiff.snapshot(vm, address(core), CCY)));
    }

    function test_poke_emptyGateReplyHoldsLast() public {
        MalformedOracleGate bad = new MalformedOracleGate();
        _assertMalformedReplyHoldsLast(bad, MalformedOracleGate.Reply.EMPTY);
    }

    function test_poke_shortGateReplyHoldsLast() public {
        MalformedOracleGate bad = new MalformedOracleGate();
        _assertMalformedReplyHoldsLast(bad, MalformedOracleGate.Reply.SHORT);
    }

    function test_poke_oversizedGateReplyHoldsLast() public {
        MalformedOracleGate bad = new MalformedOracleGate();
        _assertMalformedReplyHoldsLast(bad, MalformedOracleGate.Reply.OVERSIZED);
    }

    function test_poke_returnBombHoldsLast() public {
        MalformedOracleGate bad = new MalformedOracleGate();
        _assertMalformedReplyHoldsLast(bad, MalformedOracleGate.Reply.RETURN_BOMB);
    }

    function test_poke_noncanonicalBoolHoldsLast() public {
        MalformedOracleGate bad = new MalformedOracleGate();
        _assertMalformedReplyHoldsLast(bad, MalformedOracleGate.Reply.NONCANONICAL_BOOL);
    }

    function test_poke_acceptsOutOfRangeUnusedReason() public {
        MalformedOracleGate bad = new MalformedOracleGate();
        bad.setReply(MalformedOracleGate.Reply.ACCEPTED_INVALID_REASON);
        core.seedOracleGate(CCY, address(bad));
        vm.warp(block.timestamp + 1);

        core.poke(CCY);

        (uint256 rate, uint64 acceptedAt,) = _state();
        assertEq(rate, 19e18);
        assertEq(acceptedAt, uint64(block.timestamp));
    }

    function _assertMalformedReplyHoldsLast(MalformedOracleGate bad, MalformedOracleGate.Reply reply) internal {
        bad.setReply(reply);
        core.seedOracleGate(CCY, address(bad));
        CoreStateDiff.Snapshot memory before_ = CoreStateDiff.snapshot(vm, address(core), CCY);

        core.poke(CCY);

        assertTrue(CoreStateDiff.identical(before_, CoreStateDiff.snapshot(vm, address(core), CCY)));
    }

    function test_poke_reentrantGateCannotOpenNestedDoor() public {
        ReentrantOracleGate bad = new ReentrantOracleGate(core, CCY);
        bad.setAttack(ReentrantOracleGate.Attack.NESTED_POKE);
        bad.setNextRate(19e18);
        core.seedOracleGate(CCY, address(bad));

        core.poke(CCY);

        assertEq(bad.observedRevertSelector(), Errors.VFC__AlreadyUnlocked.selector);
        (uint256 rate,,) = _state();
        assertEq(rate, 19e18, "outer gate call completed");
    }

    function test_poke_reentrantGateSessionInteriorExtractionDiesAtCheckpoint() public {
        ReentrantOracleGate bad = new ReentrantOracleGate(core, CCY);
        bad.setAttack(ReentrantOracleGate.Attack.SESSION_INTERIOR);
        bad.setNextRate(19e18);
        core.seedOracleGate(CCY, address(bad));

        vm.expectRevert(Errors.VFC__CurrencyNotSettled.selector);
        core.poke(CCY);

        (uint256 rate,,) = _state();
        assertEq(rate, OLD_RATE, "checkpoint unwinds acceptance");
        assertFalse(core.isUnlocked(), "revert restores lock");
    }

    /// @dev The posture the two above cannot reach: a gate that settles what it
    /// opens. The checkpoint accepts it, because a cleared session is exactly
    /// what the checkpoint is for. The point is what acceptance is worth - the
    /// raw VFE comes back changed in the two repricing fields and nowhere else,
    /// and the gate holds nothing it did not hold before. Reentry through this
    /// door buys a hostile gate no state it could not reach by opening its own
    /// session and then calling this permissionless door, in either order.
    function test_poke_reentrantGateSettledSessionPersistsNothing() public {
        ReentrantOracleGate bad = new ReentrantOracleGate(core, CCY);
        bad.setAttack(ReentrantOracleGate.Attack.SETTLED_SESSION);
        bad.setNextRate(19e18);
        core.seedOracleGate(CCY, address(bad));
        vm.warp(block.timestamp + 1);
        CoreStateDiff.Snapshot memory before_ = CoreStateDiff.snapshot(vm, address(core), CCY);

        core.poke(CCY);

        assertTrue(bad.nestedSettled(), "nested session ran and cleared");
        CoreStateDiff.Snapshot memory after_ = CoreStateDiff.snapshot(vm, address(core), CCY);
        assertTrue(CoreStateDiff.onlyOracleFieldsChanged(before_, after_), "settled reentry moves nothing else");
        assertEq(core.balanceOf(address(bad), uint256(CCY)), 0, "gate keeps no claim");
        (uint256 rate,,) = _state();
        assertEq(rate, 19e18, "acceptance stands");
        assertFalse(core.isUnlocked(), "direct door closed");
    }

    function test_poke_revertsForUnregisteredCurrency() public {
        vm.expectRevert(Errors.VFC__NotVFiat.selector);
        core.poke("UNKNOWN");
    }

    function test_fuzz_poke_holdLastAndAcceptanceTimeMonotonic(
        uint8 firstAction,
        uint8 secondAction,
        uint256 firstRate,
        uint256 secondRate,
        uint32 firstJump,
        uint32 secondJump
    ) public {
        firstAction = uint8(bound(firstAction, 0, 2));
        secondAction = uint8(bound(secondAction, 0, 2));
        firstRate = bound(firstRate, OLD_RATE, 100e18);
        secondRate = bound(secondRate, firstRate, 100e18);
        firstJump = uint32(bound(firstJump, 0, 1 days));
        secondJump = uint32(bound(secondJump, 0, 1 days));

        uint256 initialAt = block.timestamp;
        uint256 firstAt = initialAt + firstJump;
        uint256 secondAt = firstAt + secondJump;
        uint256 expectedRate = OLD_RATE;
        uint64 expectedAcceptedAt = uint64(initialAt);

        vm.warp(firstAt);
        if (firstAction == 0) {
            gate.setNextRate(firstRate);
            gate.setVerdict(true, IOracleGate.RejectReason.NONE);
            core.seedOracleGate(CCY, address(gate));
            expectedRate = firstRate;
            expectedAcceptedAt = uint64(firstAt);
        } else if (firstAction == 1) {
            gate.setNextRate(firstRate);
            gate.setVerdict(false, IOracleGate.RejectReason.NO_PRINT);
            core.seedOracleGate(CCY, address(gate));
        } else {
            core.seedOracleGate(CCY, SILENT_GATE);
        }
        core.poke(CCY);
        (uint256 rateAfterFirst, uint64 timeAfterFirst,) = _state();
        assertEq(rateAfterFirst, expectedRate);
        assertEq(timeAfterFirst, expectedAcceptedAt);

        vm.warp(secondAt);
        if (secondAction == 0) {
            gate.setNextRate(secondRate);
            gate.setVerdict(true, IOracleGate.RejectReason.NONE);
            core.seedOracleGate(CCY, address(gate));
            expectedRate = secondRate;
            expectedAcceptedAt = uint64(secondAt);
        } else if (secondAction == 1) {
            gate.setNextRate(secondRate);
            gate.setVerdict(false, IOracleGate.RejectReason.NO_PRINT);
            core.seedOracleGate(CCY, address(gate));
        } else {
            core.seedOracleGate(CCY, SILENT_GATE);
        }
        core.poke(CCY);
        (uint256 rateAfterSecond, uint64 timeAfterSecond,) = _state();
        assertEq(rateAfterSecond, expectedRate);
        assertEq(timeAfterSecond, expectedAcceptedAt);
        assertGe(rateAfterSecond, rateAfterFirst, "rate is monotonic across accepted prints");
        assertGe(timeAfterSecond, timeAfterFirst, "acceptance clock is monotonic");
    }
}
