// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {VARQLib} from "src/lib/VARQLib.sol";

/// @dev Test-only wrapper that exposes the internal functions of `VARQLib`, which Foundry cannot call directly.
contract VARQLibHarness {
    function exercisable(uint256 optR, uint256 available, uint256 required, uint256 rate)
        external
        pure
        returns (uint256)
    {
        return VARQLib.exercisable(optR, available, required, rate);
    }

    function maxExitUnderpayUnits() external pure returns (uint256) {
        return VARQLib.MAX_EXIT_UNDERPAY_UNITS;
    }
}
