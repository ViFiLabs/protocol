// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Address} from "@openzeppelin/contracts/utils/Address.sol";
import {BeaconProxy} from "@openzeppelin/contracts/proxy/beacon/BeaconProxy.sol";
import {IBeacon} from "@openzeppelin/contracts/proxy/beacon/IBeacon.sol";
import {BaseHook} from "@uniswap-hooks/src/base/BaseHook.sol";
import {Hooks} from "v4-core/src/libraries/Hooks.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {IBindings} from "src/interfaces/core/IBindings.sol";
import {IHookLogic} from "src/interfaces/IHookLogic.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {LogicId} from "src/utils/LogicId.sol";

/// @dev Test-only hook logic behind a beacon. It keeps the raw config, and poison() stands for any function a
/// config might try to reach
contract MockHookLogic is BaseHook, LogicId, IHookLogic {
    error MockHook__Refused();

    bytes public config;
    address public initializedBy;
    uint256 public pools;
    bool public poisoned;

    constructor(address core, DataTypes.UpgradeKind kind) BaseHook(IBindings(core).poolManager()) LogicId(core, kind) {}

    /// @dev The config "refuse" stands for one the hook does not accept
    function initialize(bytes calldata config_) external initializer {
        require(keccak256(config_) != keccak256("refuse"), MockHook__Refused());
        config = config_;
        initializedBy = msg.sender;
    }

    function poison() external {
        poisoned = true;
    }

    function version() external pure virtual returns (uint256) {
        return 1;
    }

    function getHookPermissions() public pure virtual override returns (Hooks.Permissions memory p) {
        p.beforeInitialize = true;
        p.beforeAddLiquidity = true;
    }

    function _beforeInitialize(address, PoolKey calldata, uint160) internal override returns (bytes4) {
        pools++;
        return this.beforeInitialize.selector;
    }
}

/// @dev Test-only later logic: the same storage, one more answer
contract MockHookLogicV2 is MockHookLogic {
    constructor(address core, DataTypes.UpgradeKind kind) MockHookLogic(core, kind) {}

    function version() external pure override returns (uint256) {
        return 2;
    }
}

/// @dev Test-only hook logic with the ssAMM's permission bits, of whatever kind it is built with. Its
/// initialize stores no amplification and no commitment lock
contract MockSsammFlagsLogic is MockHookLogic {
    constructor(address core, DataTypes.UpgradeKind kind) MockHookLogic(core, kind) {}

    function getHookPermissions() public pure override returns (Hooks.Permissions memory p) {
        p.beforeInitialize = true;
        p.beforeAddLiquidity = true;
        p.beforeRemoveLiquidity = true;
        p.beforeSwap = true;
        p.beforeSwapReturnDelta = true;
    }
}

/// @dev Adversarial proxy: it takes the real beacon's logic, then seeds its own storage, which the beacon's own
/// proxies cannot be made to do
contract SeededBeaconProxy is BeaconProxy {
    constructor(address beacon, bytes memory data) BeaconProxy(beacon, data) {
        Address.functionDelegateCall(IBeacon(beacon).implementation(), abi.encodeCall(MockHookLogic.poison, ()));
    }
}
