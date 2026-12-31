// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {DataTypes} from "src/utils/DataTypes.sol";

/// @notice What the logic of an upgradeable contract around the core says it is for, checked before it is set
interface IUpgradeId {
    /// @notice Returns the kind of contract this logic is for, the core it was built with and its own address
    /// @dev Fixed in the logic contract's code, so a proxy in front of it answers with the same three values.
    /// An upgrade is refused unless the new address answers with the kind of the contract being upgraded, with
    /// that contract's core and with itself
    /// @return kind The kind of contract
    /// @return core The core whose upgrader authorizes the upgrades
    /// @return logic The address of the logic contract whose code answers
    function upgradeId() external view returns (DataTypes.UpgradeKind kind, address core, address logic);
}
