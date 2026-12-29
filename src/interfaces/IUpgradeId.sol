// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {DataTypes} from "src/utils/DataTypes.sol";

/// @notice What the logic of an upgradeable contract around the core says it is for, checked before it is set
interface IUpgradeId {
    /// @notice Returns the kind of contract this logic is for and the core it was built with
    /// @dev Fixed in the logic contract's code. An upgrade is refused unless the new logic answers with the kind
    /// of the contract being upgraded and with that contract's core
    /// @return kind The kind of contract
    /// @return core The core whose upgrader authorizes the upgrades
    function upgradeId() external view returns (DataTypes.UpgradeKind kind, address core);
}
