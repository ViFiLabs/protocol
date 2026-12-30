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
        // The call is built here, so config cannot name another function of the logic.
        bytes memory initialization = abi.encodeCall(IHookLogic.initialize, (config));
        bytes memory initCode =
            abi.encodePacked(type(BeaconProxy).creationCode, abi.encode(address(this), initialization));
        proxy = Create2.computeAddress(salt, keccak256(initCode));
        // A proxy that another caller deployed first is the same proxy, so it serves this one.
        if (isProxy[proxy]) return proxy;
        _checkFlags(proxy);

        // The proxy's constructor runs initialize.
        //slither-disable-next-line unused-return , the address is the one computed above
        Create2.deploy(0, salt, initCode);

        // Written after the create, against effects first, so a listed proxy always has its code and its
        // initialized storage, also to a call that initialize makes.
        isProxy[proxy] = true;
        emit ProxyDeployed(proxy, salt);
    }

    /// @inheritdoc IHookBeacon
    function upgradeTo(address next) external {
        _checkUpgrade(next, i_kind);
        _checkFlags(next);

        implementation = next;
        emit Upgraded(next);
    }
}
