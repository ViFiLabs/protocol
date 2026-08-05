// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {LockHarness, PlanRouter, RevertingRouter} from "test/utils/LockHarness.sol";
import {Errors} from "src/utils/Errors.sol";

/// @notice Suite for the lock lifecycle (spec 2.1, 5.1): one checkpoint, two
/// doors, settled-close enforcement over the vendored v4 machinery. The
/// session-fuzz harness at the bottom is the foundation the clearing (#27)
/// and primitive suites extend.
contract ViFiCoreLockTest is Test {
    LockHarness internal core;
    PlanRouter internal router;

    function setUp() public {
        // No external leg in this suite: any non-zero boundary asset does.
        core = new LockHarness(address(0xA0));
        router = new PlanRouter(core);
    }

    function _ops(bytes memory ops) internal returns (bytes memory) {
        return router.run(ops);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                       the plan door                        */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_unlock_roundTripReturnsCallbackResult() public {
        bytes memory result = _ops("");
        assertEq(abi.decode(result, (string)), "done", "callback result round-trips");
        assertFalse(core.isUnlocked(), "lock closed after the session");
    }

    function test_unlock_nestedUnlockReverts() public {
        vm.expectRevert(Errors.VFC__AlreadyUnlocked.selector);
        _ops(hex"04");
    }

    function test_unlock_unsettledCloseReverts() public {
        vm.expectRevert(Errors.VFC__CurrencyNotSettled.selector);
        _ops(hex"02");
    }

    function test_unlock_settledCloseSucceeds() public {
        _ops(hex"0203");
        assertFalse(core.isUnlocked());
        assertEq(core.deltaCount(), 0);
    }

    function test_unlock_revertingCallbackBubbles() public {
        RevertingRouter bad = new RevertingRouter(core);
        vm.expectRevert(RevertingRouter.RouterBoom.selector);
        bad.run();
        assertFalse(core.isUnlocked(), "revert unwinds the lock with the tx");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      the direct door                       */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_directDoor_runsAndCloses() public {
        core.directEntry("A", false);
        assertFalse(core.isUnlocked(), "closed after the direct session");
        assertEq(core.touchedCount(), 0, "touched set cleared at close");
    }

    function test_directDoor_unsettledRevertsIdentically() public {
        // the equivalence claim of spec 5.1: the direct door exits through the
        // SAME close-assert, so an unsettled delta reverts with the same error.
        vm.expectRevert(Errors.VFC__CurrencyNotSettled.selector);
        core.directEntry("A", true);
    }

    function test_directDoor_blockedWhilePlanOpen() public {
        vm.expectRevert(Errors.VFC__AlreadyUnlocked.selector);
        _ops(hex"05");
    }

    function test_unlock_blockedWhileDirectOpen() public {
        vm.expectRevert(Errors.VFC__AlreadyUnlocked.selector);
        core.directEntryNestingUnlock();
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                 the session-interior gate                  */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_onlyWhenUnlocked_revertsOutsideSession() public {
        vm.expectRevert(Errors.VFC__CoreLocked.selector);
        core.interiorEntry("A");
    }

    function test_onlyWhenUnlocked_allowedInsidePlanSession() public {
        // op 7 = interior entry (touches "C"), op 6 records the count
        _ops(hex"0706");
        assertEq(router.recordedTouched(), 1, "interior entry ran inside the plan session");
    }

    function test_onlyWhenUnlocked_allowedInsideSelfLockSession() public {
        core.directEntryCallingInterior();
        assertFalse(core.isUnlocked());
        assertEq(core.touchedCount(), 0, "session closed clean");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      the touched set                       */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_touch_dedupesWithinSession() public {
        // ops: touch A, touch A, touch B, record count mid-session
        _ops(hex"00000106");
        assertEq(router.recordedTouched(), 2, "A deduped, B counted");
    }

    function test_touched_clearedBetweenSessions() public {
        _ops(hex"0001");
        // a second session observes an empty set at its start
        _ops(hex"06");
        assertEq(router.recordedTouched(), 0, "set does not leak across sessions");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                            gas                             */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_unlock_gas() public {
        router.run("");
        vm.snapshotGasLastCall("unlock (empty plan)");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                       session fuzz                         */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Randomized sessions through the real router: the expected outcome
    /// is derived from the net delta count, and every path must leave the
    /// lock closed and the set empty. Ops drawn from {touch A, touch B, bump,
    /// settle-only-if-positive}.
    function test_fuzz_lock_sessionProperties(uint8[16] memory raw) public {
        bytes memory ops = new bytes(16);
        int256 net = 0;
        for (uint256 i = 0; i < 16; i++) {
            uint8 op = raw[i] % 4;
            if (op == 3 && net == 0) op = 0; // never decrement below zero
            if (op == 2) net++;
            if (op == 3) net--;
            ops[i] = bytes1(op);
        }
        if (net != 0) {
            vm.expectRevert(Errors.VFC__CurrencyNotSettled.selector);
            router.run(ops);
        } else {
            router.run(ops);
            assertEq(core.deltaCount(), 0, "settled");
        }
        assertFalse(core.isUnlocked(), "lock never persists");
        assertEq(core.touchedCount(), 0, "set never persists");
    }
}
