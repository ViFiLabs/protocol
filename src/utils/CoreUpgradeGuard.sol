// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {TransientStateLibrary} from "v4-core/src/libraries/TransientStateLibrary.sol";
import {IBindings} from "src/interfaces/core/IBindings.sol";
import {ICoreUpgrade} from "src/interfaces/core/ICoreUpgrade.sol";
import {IUpgradeId} from "src/interfaces/IUpgradeId.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";

/// @notice The checks in front of every upgrade of a contract around the core. The core's upgrader is the only
/// authority, and it is read at each upgrade, so a new upgrader of the core takes over every one of them
/// @dev Holds no storage, only immutables, so logic behind a proxy can inherit it
abstract contract CoreUpgradeGuard {
    using TransientStateLibrary for IPoolManager;

    /// @dev The core whose upgrader authorizes the upgrades
    address internal immutable i_core;
    /// @dev The core's PoolManager as it was at construction. The currency pools live in it
    IPoolManager private immutable i_lockManager;

    constructor(address _core) {
        i_core = _core;
        i_lockManager = IBindings(_core).poolManager();
    }

    /// @dev Refuses a caller that is not the core's upgrader, a call inside an open v4 lock, and logic that
    /// _checkUpgradeId refuses
    function _checkUpgrade(address next, DataTypes.UpgradeKind kind) internal view {
        if (msg.sender != ICoreUpgrade(i_core).upgrader()) {
            revert Errors.Upgrade__NotAuthorized(msg.sender, msg.sig);
        }
        // Inside an open v4 lock, new code would take over part way through an operation.
        if (i_lockManager.isUnlocked()) revert Errors.Upgrade__DuringLock();
        _checkUpgradeId(next, kind);
    }

    /// @dev Refuses logic made for another kind of contract or built with another core. It checks neither the
    /// caller nor the lock, so it also serves where a contract takes its first logic
    function _checkUpgradeId(address next, DataTypes.UpgradeKind kind) internal view {
        (DataTypes.UpgradeKind nextKind, address nextCore) = IUpgradeId(next).upgradeId();
        if (nextKind != kind) revert Errors.Upgrade__WrongKind(nextKind);
        // Another core would bring another upgrader.
        if (nextCore != i_core) revert Errors.Upgrade__WrongCore(nextCore);
    }
}
