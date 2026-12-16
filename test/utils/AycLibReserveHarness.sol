// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {AycLibHarness} from "test/utils/AycLibHarness.sol";
import {DataTypes} from "src/utils/DataTypes.sol";

/// @notice The library harness with the rounding reserve set directly, as a rounding venue's first deposit carves it
contract AycLibReserveHarness is AycLibHarness {
    constructor(IERC20 _usdc, DataTypes.RampParams memory _ramp) AycLibHarness(_usdc, _ramp) {}

    function setRoundingReserve(uint256 value) external {
        registry.roundingReserve = value;
    }
}
