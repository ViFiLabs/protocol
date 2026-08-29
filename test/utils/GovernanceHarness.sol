// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Governance} from "src/libraries/Governance.sol";
import {DataTypes} from "src/utils/DataTypes.sol";

/// @notice Thin wrapper for direct tests of Governance's internal role ladders.
contract GovernanceHarness {
    using Governance for DataTypes.Roles;

    address internal immutable i_governance;
    DataTypes.Roles internal roles;

    constructor(address _governance) {
        i_governance = _governance;
    }

    function seedRoles(address owner, address curator, address allocator, address guardian) external {
        roles = DataTypes.Roles({owner: owner, curator: curator, allocator: allocator, guardian: guardian});
    }

    function requireAtLeastCurator() external view {
        roles.requireAtLeastCurator(i_governance);
    }
}
