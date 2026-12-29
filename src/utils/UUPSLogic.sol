// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Initializable} from "@openzeppelin/contracts/proxy/utils/Initializable.sol";
import {UUPSUpgradeable} from "@openzeppelin/contracts/proxy/utils/UUPSUpgradeable.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {LogicId} from "src/utils/LogicId.sol";

/// @notice The base of the logic of each contract around the core that upgrades itself behind an ERC-1967 proxy.
/// The logic contract itself can never be initialized
/// @dev No inheriting contract can override _authorizeUpgrade again. Holds no linear storage
abstract contract UUPSLogic is LogicId, Initializable, UUPSUpgradeable {
    constructor(address _core, DataTypes.UpgradeKind _kind) LogicId(_core, _kind) {
        _disableInitializers();
    }

    /// @dev Called by upgradeToAndCall before the new logic is set
    function _authorizeUpgrade(address next) internal view override {
        _checkUpgrade(next, i_kind);
    }
}
