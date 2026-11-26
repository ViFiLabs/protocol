// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {AirlockLib} from "src/lib/AirlockLib.sol";

/// @dev Exposes the internal capacity arithmetic of `AirlockLib`, which a test cannot call directly.
contract AirlockLibHarness {
    function capacityOf(uint256 zR, uint256 zF, uint256 rate, uint256 sRes, uint256 xR, uint256 yF)
        external
        pure
        returns (uint256)
    {
        return AirlockLib.capacityOf(zR, zF, rate, sRes, xR, yF);
    }
}
