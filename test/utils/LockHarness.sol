// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ViFiCore} from "src/ViFiCore.sol";
import {Lock} from "v4-core/src/libraries/Lock.sol";
import {NonzeroDeltaCount} from "v4-core/src/libraries/NonzeroDeltaCount.sol";
import {TouchedCurrencies} from "src/libraries/TouchedCurrencies.sol";

/// @notice Test-only door to the lock machinery: exposes _touch and the
/// transient delta counter (stand-ins for the #26/#27 settlement paths), a
/// demo direct-door entry, and the session views the suites assert on.
contract LockHarness is ViFiCore {
    constructor() ViFiCore(address(1)) {}

    function touch(bytes32 ccy) external {
        _touch(ccy);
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
