// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Errors} from "src/utils/Errors.sol";

/// @notice VARQ - expansion and contraction, the rates, funding lambda, the exit
/// quadratic, and the vpAMM (spec 3.1-3.2); propagates the vFiat proxy ERC-20
/// `Transfer` on the mint/burn it performs (spec 6.3).
/// @dev Stateless internal library in the v4 PoolManager pattern (spec 5,
/// https://github.com/ViFiLabs/protocol_design_docs/blob/main/tech-spec/vificore-tech-spec.md#5-interfaces-bases-and-libraries):
/// members inline into ViFiCore at compile time. State-touching members take the
/// `CoreStorage` struct (#22) as their first `storage` parameter and attach via
/// `using VARQ for CoreStorage` - never `using ... for *`. Bodies land with their tickets.
library VARQ {
    /// @notice Exit-quadratic root (CM Def. 7): the optimal split of exit fiat between the pool
    ///         leg and the exercise leg.
    /// @dev Args `(xR, yF, pR, dF)`, all 18d WAD - the two reserves, the redemption price, and the
    ///      exit fiat. Spec 3.2:
    ///      `((dF + yF + pR*xR) - sqrt((dF + yF + pR*xR)^2 - 4*pR*xR*dF)) / (2*pR)`.
    ///      Rounds DOWN to at most the exact root, so the caller's floored legs sum to at most
    ///      `dF` and its residual subtraction cannot underflow.
    function optimalR(uint256, uint256, uint256, uint256) internal pure returns (uint256) {
        revert Errors.VARQ__NotImplemented();
    }

    /// @notice Integer square root of `x`, floored: the greatest `r` such that `r * r <= x`.
    /// @dev The exit quadratic's discriminant term; spec 12 names it among the bytecode-heavy
    ///      members. Body lands later.
    function sqrt(uint256) internal pure returns (uint256) {
        revert Errors.VARQ__NotImplemented();
    }
}
