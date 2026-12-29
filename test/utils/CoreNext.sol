// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Addresses} from "script/helpers/Addresses.sol";
import {MetaVifi} from "src/MetaVifi.sol";

/// @notice Test-only: a next version of the core. It takes the limits a release may change, adds a per-currency
/// mapping that a reinitializer fills, and adds one role-gated function. It changes nothing else
contract CoreNext is MetaVifi {
    struct Limits {
        uint256 pauseMax;
        uint256 defendWindow;
        TerminationParams termination;
    }

    /// @notice A per-currency value this version adds. A currency from before the upgrade reads zero until it is filled
    mapping(bytes32 id => uint256 value) public newValueOf;

    /// @notice How often newDoor ran
    uint256 public hits;

    constructor(address gov, Limits memory limits, address upgrader_)
        MetaVifi(
            Addresses.USDC,
            Addresses.POOL_MANAGER,
            1.5e18,
            gov,
            limits.pauseMax,
            limits.defendWindow,
            2_500,
            limits.termination,
            upgrader_
        )
    {}

    /// @dev Meant to run as the call data of the upgrade. It is gated on the upgrader, so that nobody else can run it
    /// when an upgrade leaves it out
    function initializeNewValue(uint256 value) external reinitializer(2) {
        _onlyUpgrader();
        for (uint256 i = 0; i < currencyIds.length; i++) {
            newValueOf[currencyIds[i]] = value;
        }
    }

    function newDoor() external onlyGovernance {
        hits++;
    }
}
