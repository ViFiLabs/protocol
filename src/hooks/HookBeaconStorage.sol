// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Hooks} from "v4-core/src/libraries/Hooks.sol";
import {IHookBeacon} from "src/interfaces/IHookBeacon.sol";
import {CoreUpgradeGuard} from "src/utils/CoreUpgradeGuard.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";

/// @dev The state of HookBeacon
abstract contract HookBeaconStorage is CoreUpgradeGuard, IHookBeacon {
    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                       Storage Variables                    */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/
    DataTypes.UpgradeKind internal immutable i_kind;
    uint160 internal immutable i_flags;
    /// @inheritdoc IHookBeacon
    address public implementation;
    /// @inheritdoc IHookBeacon
    mapping(address proxy => bool listed) public isProxy;

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                         Constructor                        */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/
    /// @dev The first logic passes the same checks on itself as a later one. No upgrader acts here
    constructor(address _core, DataTypes.UpgradeKind _kind, uint160 _flags, address _implementation)
        CoreUpgradeGuard(_core)
    {
        i_kind = _kind;
        i_flags = _flags;
        _checkLogicId(_implementation, _kind);
        _checkFlags(_implementation);
        implementation = _implementation;
        emit Upgraded(_implementation);
    }

    /// @dev Refuses an address whose v4 permission bits are not the beacon's
    function _checkFlags(address account) internal view {
        // v4 reads a hook's callbacks from the low bits of its address, and BaseHook checks them only where the
        // logic is built, so the logic and every proxy are checked here.
        if (uint160(account) & Hooks.ALL_HOOK_MASK != i_flags) revert Errors.HookBeacon__WrongFlags(account);
    }
}
