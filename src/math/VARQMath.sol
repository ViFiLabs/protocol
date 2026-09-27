// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";

/// @notice I2's funding rule, which the mint sizes its R leg with. WAD in, WAD out; no Uniswap, no
/// tokens, no storage.
/// @dev `fundedR` is `_fundedR`'s old body moved here unaltered, so a second caller that sizes a
/// mint cannot apply a different rule from the one the mint executes.
library VARQMath {
    /// @notice I2's split (`core-maths.md:231`) as one expression: the R an issuance of `deltaU`
    /// mints at funding rate `lam`, `Delta_R = Delta_U + min(Delta_U(lambda-1), C_U)`.
    /// @dev `MetaVifi._fundedR` carries the argument (why one expression is exact where canon's
    /// literal two legs floor twice). `budget` is `C_U` in WAD and is ignored at `lam <= 1`,
    /// where issuance spends nothing.
    function fundedR(uint256 deltaU, uint256 lam, uint256 budget) internal pure returns (uint256) {
        uint256 issued = Math.mulDiv(deltaU, lam, 1e18); // Delta_U*lambda, the unbudgeted rule
        if (lam <= 1e18) return issued;
        return issued - deltaU > budget ? deltaU + budget : issued;
    }
}
