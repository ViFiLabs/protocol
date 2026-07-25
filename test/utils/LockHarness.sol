// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ViFiCore} from "src/ViFiCore.sol";
import {Lock} from "v4-core/src/libraries/Lock.sol";
import {NonzeroDeltaCount} from "v4-core/src/libraries/NonzeroDeltaCount.sol";
import {CurrencyDelta} from "src/libraries/CurrencyDelta.sol";
import {TouchedCurrencies} from "src/libraries/TouchedCurrencies.sol";

/// @notice Test-only door to the lock machinery: exposes _touch, the core's
/// delta accounting, the raw transient counter (still standing in for the #27
/// clearing verbs), a demo direct-door entry, and the session views.
contract LockHarness is ViFiCore {
    constructor() ViFiCore(address(1)) {}

    function touch(bytes32 ccy) external {
        _touch(ccy);
    }

    /// @dev The core's delta write path, session-gated as the clearing verbs
    /// (#27) will be. The bump/settle pair below drives the counter directly
    /// and knows nothing about slots.
    function accountDelta(bytes32 key, int128 delta, address target) external onlyWhenUnlocked {
        _accountDelta(key, delta, target);
    }

    function bumpDelta() external {
        NonzeroDeltaCount.increment();
    }

    function settleDelta() external {
        NonzeroDeltaCount.decrement();
    }

    function deltaCount() external view returns (uint256) {
        return NonzeroDeltaCount.read();
    }

    function isUnlocked() external view returns (bool) {
        return Lock.isUnlocked();
    }

    function touchedCount() external view returns (uint256) {
        return TouchedCurrencies.count();
    }

    function touchedAt(uint256 i) external view returns (bytes32) {
        return TouchedCurrencies.at(i);
    }

    /// @dev Demo direct-door entry standing in for the future keeper/vault/
    /// lifecycle surface; optionally leaves an unsettled delta to prove the
    /// door exits through the identical close-assert.
    function directEntry(bytes32 ccy, bool leaveUnsettled) external selfLock {
        _touch(ccy);
        if (leaveUnsettled) NonzeroDeltaCount.increment();
    }

    /// @dev Demo session-interior entry standing in for the future primitives
    /// and settlement verbs; touches so success is observable.
    function interiorEntry(bytes32 ccy) external onlyWhenUnlocked {
        _touch(ccy);
    }

    /// @dev A selfLock session calling an interior entry: both doors open
    /// sessions the interior gate accepts.
    function directEntryCallingInterior() external selfLock {
        this.interiorEntry("A");
    }

    /// @dev Direct entry that tries to open the plan door mid-session.
    function directEntryNestingUnlock() external selfLock {
        this.unlock("");
    }
}

/// @notice Programmable real-actor router (AGENTS 13): executes an encoded op
/// list against the harness inside unlockCallback. Ops: 0 touch A, 1 touch B,
/// 2 bump, 3 settle, 4 nested unlock, 5 direct entry, 6 record touchedCount.
contract PlanRouter {
    LockHarness internal immutable i_core;
    uint256 public recordedTouched;

    constructor(LockHarness core) {
        i_core = core;
    }

    function run(bytes memory ops) external returns (bytes memory) {
        return i_core.unlock(ops);
    }

    function unlockCallback(bytes calldata ops) external returns (bytes memory) {
        for (uint256 i = 0; i < ops.length; i++) {
            uint8 op = uint8(ops[i]);
            if (op == 0) i_core.touch("A");
            else if (op == 1) i_core.touch("B");
            else if (op == 2) i_core.bumpDelta();
            else if (op == 3) i_core.settleDelta();
            else if (op == 4) i_core.unlock("");
            else if (op == 5) i_core.directEntry("A", false);
            else if (op == 6) recordedTouched = i_core.touchedCount();
            else if (op == 7) i_core.interiorEntry("C");
        }
        return abi.encode("done");
    }
}

/// @notice Real-actor router for the delta round trip: writes deltas through
/// the core's accounting, reads them back through the exttload window, then
/// settles so the close-assert passes.
/// @dev A contract rather than the test body because a delta lives in the
/// core's transient store for exactly one transaction, and `--isolate` makes
/// every top-level call its own: a write and a read issued separately would
/// read zero. Write and read must share one callback or the test measures
/// nothing.
/// @dev The two reads are the consumer-agreement evidence, neither from the
/// account that wrote the slot: `viaLibrary` re-derives it through the shared
/// library as ViFiRouter will (#31), `viaSpecExpression` through spec 3.8.1's
/// lens expression inline, as ViFiLens will (#38). They agree trivially while
/// the library body IS that expression, and diverge the day it is reimplemented
/// in assembly and mismasked - which is what they are here to catch.
/// @dev Keys are a list so one session can hold several: two ids open at once
/// show they do not alias, one key written twice shows the counter tracks
/// nonzero-ness and not magnitude.
contract DeltaRouter {
    LockHarness internal immutable i_core;

    /// @dev Recorded per key, in storage so the session's reads outlive it.
    int256[] public viaLibrary;
    int256[] public viaSpecExpression;
    /// @dev Sampled while the session is open; after close it is zero by design.
    uint256 public deltaCountMidSession;

    constructor(LockHarness core) {
        i_core = core;
    }

    function roundTrip(bytes32[] memory keys, int128[] memory deltas) external {
        i_core.unlock(abi.encode(keys, deltas, true));
    }

    /// @dev The same session without the settle leg: the deltas stay open, so
    /// the close-assert must reject it.
    function roundTripUnsettled(bytes32[] memory keys, int128[] memory deltas) external {
        i_core.unlock(abi.encode(keys, deltas, false));
    }

    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        (bytes32[] memory keys, int128[] memory deltas, bool settle) = abi.decode(data, (bytes32[], int128[], bool));
        // cleared per session so a second one never reads the first's values
        delete viaLibrary;
        delete viaSpecExpression;

        for (uint256 i = 0; i < keys.length; i++) {
            i_core.accountDelta(keys[i], deltas[i], address(this));
        }
        for (uint256 i = 0; i < keys.length; i++) {
            viaLibrary.push(int256(uint256(i_core.exttload(CurrencyDelta._computeSlot(address(this), keys[i])))));
            viaSpecExpression.push(int256(uint256(i_core.exttload(keccak256(abi.encode(address(this), keys[i]))))));
        }
        deltaCountMidSession = i_core.deltaCount();

        if (settle) {
            for (uint256 i = 0; i < keys.length; i++) {
                i_core.accountDelta(keys[i], -deltas[i], address(this));
            }
        }
        return "";
    }
}

/// @notice Adversarial callback that always reverts (one mock per trust
/// boundary, AGENTS 13).
contract RevertingRouter {
    LockHarness internal immutable i_core;

    error RouterBoom();

    constructor(LockHarness core) {
        i_core = core;
    }

    function run() external {
        i_core.unlock("");
    }

    function unlockCallback(bytes calldata) external pure returns (bytes memory) {
        revert RouterBoom();
    }
}
