// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {LockHarness, DeltaRouter} from "test/utils/LockHarness.sol";
import {Errors} from "src/utils/Errors.sol";

/// @notice Suite for the core's delta accounting over the spec 6.4 derivation:
/// a key written through the core reads back unchanged through the exttload
/// window, high bits included. Every session runs through the real router,
/// because a delta exists only inside one.
contract ViFiCoreDeltaTest is Test {
    LockHarness internal core;
    DeltaRouter internal router;

    /// @dev The external-token case and two vFiat versions of it: three slots
    /// here, one between them under v4's mask.
    bytes32 internal constant ADDRESS_KEY = bytes32(uint256(0xc0ffee));
    bytes32 internal constant VERSIONED_KEY = bytes32((uint256(1) << 160) | uint256(0xc0ffee));
    bytes32 internal constant VERSIONED_KEY_V2 = bytes32((uint256(2) << 160) | uint256(0xc0ffee));

    function setUp() public {
        // No external leg in this suite: any non-zero boundary asset does.
        core = new LockHarness(address(0xA0));
        router = new DeltaRouter(core);
    }

    /// @dev Plan builders: the router takes parallel key/delta lists, so a test
    /// reads as the session it drives.
    function _one(bytes32 key) internal pure returns (bytes32[] memory keys) {
        keys = new bytes32[](1);
        keys[0] = key;
    }

    function _one(int128 delta) internal pure returns (int128[] memory deltas) {
        deltas = new int128[](1);
        deltas[0] = delta;
    }

    function _pair(bytes32 a, bytes32 b) internal pure returns (bytes32[] memory keys) {
        keys = new bytes32[](2);
        (keys[0], keys[1]) = (a, b);
    }

    function _pair(int128 a, int128 b) internal pure returns (int128[] memory deltas) {
        deltas = new int128[](2);
        (deltas[0], deltas[1]) = (a, b);
    }

    function _triple(bytes32 a, bytes32 b, bytes32 c) internal pure returns (bytes32[] memory keys) {
        keys = new bytes32[](3);
        (keys[0], keys[1], keys[2]) = (a, b, c);
    }

    function _triple(int128 a, int128 b, int128 c) internal pure returns (int128[] memory deltas) {
        deltas = new int128[](3);
        (deltas[0], deltas[1], deltas[2]) = (a, b, c);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                  the exttload round trip                   */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The external-token case: dropping the mask leaves it unchanged.
    function test_accountDelta_addressShapedKeyRoundTrips() public {
        router.roundTrip(_one(ADDRESS_KEY), _one(int128(42)));
        assertEq(router.viaLibrary(0), 42);
    }

    /// @dev The ticket's own case: an id with nonzero high bits survives the
    /// write and the read back out.
    function test_accountDelta_highBitIdRoundTrips() public {
        router.roundTrip(_one(VERSIONED_KEY), _one(int128(-99)));
        assertEq(router.viaLibrary(0), -99);
    }

    /// @dev The boundary pair: an all-ones key and the widest legal delta.
    function test_accountDelta_maxKeyRoundTrips() public {
        router.roundTrip(_one(bytes32(type(uint256).max)), _one(type(int128).max));
        assertEq(router.viaLibrary(0), int256(type(int128).max));
    }

    /// @dev The bug this ticket prevents, at the core level: two ids differing
    /// only above bit 160 hold independent deltas. Under v4's mask they share a
    /// slot and the second write clobbers the first.
    function test_accountDelta_idsSharingLow160BitsDoNotAlias() public {
        router.roundTrip(_pair(VERSIONED_KEY, VERSIONED_KEY_V2), _pair(int128(11), int128(22)));

        assertEq(router.viaLibrary(0), 11, "v1 kept its own delta");
        assertEq(router.viaLibrary(1), 22, "v2 kept its own delta");
        assertEq(router.deltaCountMidSession(), 2, "two open keys, not one");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    consumer agreement                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The core wrote the slot; the router re-derives it from the shared
    /// library and the lens-shaped read from spec 3.8.1's inline expression.
    /// Neither reader wrote it, and neither runs in the writer's account.
    function test_fuzz_accountDelta_consumersAgree(bytes32 key, int128 delta) public {
        delta = int128(bound(delta, type(int128).min + 1, type(int128).max));

        router.roundTrip(_one(key), _one(delta));

        assertEq(router.viaLibrary(0), int256(delta), "library derivation");
        assertEq(router.viaSpecExpression(0), int256(delta), "spec 3.8.1 derivation");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                  the settlement counter                    */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev A zero delta returns before touching the slot, so it neither opens a
    /// key nor leaves one for the close to settle.
    function test_accountDelta_zeroDeltaIsNoOp() public {
        router.roundTrip(_one(VERSIONED_KEY), _one(int128(0)));
        assertEq(router.viaLibrary(0), 0);
        assertEq(router.deltaCountMidSession(), 0, "a zero delta opens nothing");
    }

    /// @dev The counter tracks nonzero-ness, not magnitude: a key already open
    /// accumulates without counting again.
    function test_accountDelta_countsZeroToNonzeroOnce() public {
        router.roundTrip(_pair(VERSIONED_KEY, VERSIONED_KEY), _pair(int128(5), int128(6)));
        assertEq(router.viaLibrary(0), 11, "accumulated on one slot");
        assertEq(router.deltaCountMidSession(), 1, "counted once");
    }

    /// @dev The other zero crossing: a key settled to zero mid-session and
    /// reopened counts a second time, so the counter ends the writes at one,
    /// not zero (the settle-to-zero decremented) and not two (each open
    /// counted from a zero previous, never twice for one key held open).
    function test_accountDelta_reopenedKeyCountsAgain() public {
        router.roundTrip(
            _triple(VERSIONED_KEY, VERSIONED_KEY, VERSIONED_KEY), _triple(int128(7), int128(-7), int128(3))
        );
        assertEq(router.viaLibrary(2), 3, "reopened value stands");
        assertEq(router.deltaCountMidSession(), 1, "reopen counted again after settling to zero");
    }

    /// @dev The happy path end to end: a delta opened and settled inside one
    /// session leaves the counter at zero and the lock closed.
    function test_accountDelta_settledCloseSucceeds() public {
        router.roundTrip(_one(VERSIONED_KEY), _one(int128(7)));
        assertEq(core.deltaCount(), 0, "settled at close");
        assertFalse(core.isUnlocked(), "session closed");
    }

    /// @dev The deltas are wired into the landed close-assert, not parallel to
    /// it: one left open reverts the session.
    function test_accountDelta_unsettledCloseReverts() public {
        vm.expectRevert(Errors.VFC__CurrencyNotSettled.selector);
        router.roundTripUnsettled(_one(VERSIONED_KEY), _one(int128(7)));
    }

    /// @dev Deltas exist only inside a session: the write is gated, not merely
    /// meaningless, outside one.
    function test_accountDelta_revertsOutsideSession() public {
        vm.expectRevert(Errors.VFC__CoreLocked.selector);
        core.accountDelta(VERSIONED_KEY, 1, address(this));
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                            gas                             */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The baseline the #27 clearing verbs regress against: one session
    /// opening, reading, and settling a single versioned key.
    function test_accountDelta_gas() public {
        router.roundTrip(_one(VERSIONED_KEY), _one(int128(7)));
        vm.snapshotGasLastCall("delta session (open, read, settle one key)");
    }
}
