// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {CoreLib} from "src/lib/CoreLib.sol";

/// @dev Exposes the internal price arithmetic of `CoreLib`, which a test cannot call directly.
contract CoreLibHarness {
    function rhoFromSqrtPrice(uint160 sqrtPriceX96, bool ftIsCurrency0) external pure returns (uint256) {
        return CoreLib.rhoFromSqrtPrice(sqrtPriceX96, ftIsCurrency0);
    }
}
