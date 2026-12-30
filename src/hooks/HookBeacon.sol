// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {BeaconProxy} from "@openzeppelin/contracts/proxy/beacon/BeaconProxy.sol";
import {Create2} from "@openzeppelin/contracts/utils/Create2.sol";
import {HookBeaconStorage} from "src/hooks/HookBeaconStorage.sol";
import {IHookBeacon} from "src/interfaces/IHookBeacon.sol";
import {IHookLogic} from "src/interfaces/IHookLogic.sol";
import {DataTypes} from "src/utils/DataTypes.sol";

/*
 _    _             _    ____
| |  | |           | |  |  _ \
| |__| | ___   ___ | | _| |_) | ___  __ _  ___ ___  _ __
|  __  |/ _ \ / _ \| |/ /  _ < / _ \/ _` |/ __/ _ \| '_ \
| |  | | (_) | (_) |   <| |_) |  __/ (_| | (_| (_) | | | |
|_|  |_|\___/ \___/|_|\_\____/ \___|\__,_|\___\___/|_| |_|
*/

contract HookBeacon is HookBeaconStorage {
    constructor(address _core, DataTypes.UpgradeKind _kind, uint160 _flags, address _implementation)
        HookBeaconStorage(_core, _kind, _flags, _implementation)
    {}

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    External functions                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @inheritdoc IHookBeacon
    function deploy(bytes32 salt, bytes calldata config) external returns (address proxy) {
        bytes memory initCode = _initCode(config);
        proxy = Create2.computeAddress(salt, keccak256(initCode));
        // A proxy that another caller deployed first is the same proxy, so it serves this one.
        if (s_isProxy[proxy]) return proxy;
        _checkFlags(proxy);

        // The proxy's constructor runs initialize.
        //slither-disable-next-line unused-return , the address is the one computed above
        Create2.deploy(0, salt, initCode);

        // Written after the create, against effects first, so a listed proxy always has its code and its
        // initialized storage, also to a call that initialize makes.
        s_isProxy[proxy] = true;
        emit ProxyDeployed(proxy, salt);
    }

    /// @inheritdoc IHookBeacon
    function upgradeTo(address next) external {
        _checkUpgrade(next, i_kind);
        _checkFlags(next);

        s_implementation = next;
        emit Upgraded(next);
    }

    /// @dev The creation code of a proxy, its constructor arguments included
    function _initCode(bytes calldata config) internal view returns (bytes memory) {
        // The call is built here, so config cannot name another function of the logic.
        bytes memory initialization = abi.encodeCall(IHookLogic.initialize, (config));
        return abi.encodePacked(type(BeaconProxy).creationCode, abi.encode(address(this), initialization));
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                   Getter functions                         */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @inheritdoc IHookBeacon
    function implementation() external view returns (address) {
        return s_implementation;
    }

    /// @inheritdoc IHookBeacon
    function initCodeHash(bytes calldata config) external view returns (bytes32) {
        return keccak256(_initCode(config));
    }

    /// @inheritdoc IHookBeacon
    function isProxy(address proxy) external view returns (bool) {
        return s_isProxy[proxy];
    }

    /// @inheritdoc IHookBeacon
    function core() external view returns (address) {
        return i_core;
    }

    /// @inheritdoc IHookBeacon
    function kind() external view returns (DataTypes.UpgradeKind) {
        return i_kind;
    }

    /// @inheritdoc IHookBeacon
    function flags() external view returns (uint160) {
        return i_flags;
    }
}
