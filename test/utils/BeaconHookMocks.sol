// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Address} from "@openzeppelin/contracts/utils/Address.sol";
import {BeaconProxy} from "@openzeppelin/contracts/proxy/beacon/BeaconProxy.sol";
import {IBeacon} from "@openzeppelin/contracts/proxy/beacon/IBeacon.sol";
import {BaseHook} from "@uniswap-hooks/src/base/BaseHook.sol";
import {Hooks} from "v4-core/src/libraries/Hooks.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {IBindings} from "src/interfaces/core/IBindings.sol";
import {IHookBeacon} from "src/interfaces/IHookBeacon.sol";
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
    function initialize(bytes calldata config_) external virtual initializer {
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

/// @dev Adversarial logic: its initialize calls the address its config names, which anyone who asks the beacon
/// for a proxy chooses
contract MockProbingHookLogic is MockHookLogic {
    constructor(address core, DataTypes.UpgradeKind kind) MockHookLogic(core, kind) {}

    function initialize(bytes calldata config_) external override initializer {
        ListingProbe(abi.decode(config_, (address))).probe();
    }
}

/// @dev The callee of MockProbingHookLogic. Inside initialize the caller's caller is the beacon, so it records
/// what that beacon says about the proxy being created, and asks it for the same proxy again
contract ListingProbe {
    IHookBeacon private immutable i_beacon;

    bytes32 private s_salt;
    address public seen;
    bool public listedMidInitialize;
    bool public servedMidInitialize;

    constructor(IHookBeacon beacon) {
        i_beacon = beacon;
    }

    function arm(bytes32 salt) external {
        s_salt = salt;
    }

    function probe() external {
        seen = msg.sender;
        listedMidInitialize = i_beacon.isProxy(msg.sender);
        try i_beacon.deploy(s_salt, abi.encode(address(this))) {
            servedMidInitialize = true;
        } catch {}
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

/// @dev `MockSsammFlagsLogic` with the VARQ hook's permission bits
contract MockVarqFlagsLogic is MockHookLogic {
    constructor(address core, DataTypes.UpgradeKind kind) MockHookLogic(core, kind) {}

    function getHookPermissions() public pure override returns (Hooks.Permissions memory p) {
        p.beforeInitialize = true;
        p.beforeAddLiquidity = true;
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
