// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {LogicId} from "src/utils/LogicId.sol";
import {UUPSLogic} from "src/utils/UUPSLogic.sol";

/// @dev Test-only logic of a contract around the core that upgrades itself
contract GuardedLogic is UUPSLogic {
    constructor(address core, DataTypes.UpgradeKind kind) UUPSLogic(core, kind) {}

    /// @dev The proxy refuses empty call data
    function initialize() external initializer {}

    /// @dev The identity check alone, as a contract runs it on the first logic it takes
    function checkLogicId(address next, DataTypes.UpgradeKind kind) external view {
        _checkLogicId(next, kind);
    }
}

/// @dev Test-only logic that a beacon would hold: it has an identity and no upgrade entry
contract PlainLogic is LogicId {
    constructor(address core, DataTypes.UpgradeKind kind) LogicId(core, kind) {}

    function initialize() external initializer {}
}

/// @dev Test-only core whose upgrader can be moved
contract MovableCore {
    address public upgrader;
    IPoolManager public immutable poolManager;

    constructor(address upgrader_, IPoolManager poolManager_) {
        upgrader = upgrader_;
        poolManager = poolManager_;
    }

    function move(address next) external {
        upgrader = next;
    }
}

/// @dev Adversarial core: it names a PoolManager and no upgrader, as a hook does
contract NoUpgraderCore {
    IPoolManager public immutable poolManager;

    constructor(IPoolManager poolManager_) {
        poolManager = poolManager_;
    }
}

/// @dev Adversarial core: it names an upgrader and no PoolManager
contract NoPoolManagerCore {
    address public upgrader;

    constructor(address upgrader_) {
        upgrader = upgrader_;
    }
}

/// @dev Adversarial logic: it answers upgradeId with an ordinal no kind has
contract UnknownKindLogic {
    address internal immutable i_core;

    constructor(address core) {
        i_core = core;
    }

    function upgradeId() external view returns (uint256, address, address) {
        return (uint256(type(DataTypes.UpgradeKind).max) + 1, i_core, address(this));
    }
}
