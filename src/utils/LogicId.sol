// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IUpgradeId} from "src/interfaces/IUpgradeId.sol";
import {CoreUpgradeGuard} from "src/utils/CoreUpgradeGuard.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";

/// @notice The identity of the logic of an upgradeable contract around the core: its kind, its core and its own
/// address, all fixed in its code. Logic that a beacon holds inherits this, and logic that upgrades itself
/// inherits UUPSLogic
/// @dev Holds no storage, only immutables
abstract contract LogicId is CoreUpgradeGuard, IUpgradeId {
    /// @dev The kind of contract this logic is for
    DataTypes.UpgradeKind internal immutable i_kind;
    /// @dev The logic's own address. Code that runs by delegation reads this value, not the address that runs it
    address private immutable i_logic = address(this);

    constructor(address _core, DataTypes.UpgradeKind _kind) CoreUpgradeGuard(_core) {
        if (_kind == DataTypes.UpgradeKind.Unset) revert Errors.Upgrade__WrongKind(_kind);
        i_kind = _kind;
    }

    /// @inheritdoc IUpgradeId
    function upgradeId() external view returns (DataTypes.UpgradeKind kind, address core, address logic) {
        return (i_kind, i_core, i_logic);
    }
}
