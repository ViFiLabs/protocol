// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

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
    ///      `dF` and its residual subtraction cannot underflow. The chain: `m = pR*xR/1e18`
    ///      floors (safe - the root is nondecreasing in `m`, since `sqrt(disc) >= |a - 2*dF|`);
    ///      the discriminant uses the cancellation-free identity
    ///      `disc = (yF + m - dF)^2 + 4*yF*dF`, exactly `a^2 - 4*m*dF` in integers and
    ///      constructively positive (CM Lemma 2 with no runtime branch); the square root CEILS
    ///      (a larger subtrahend pushes the root down); the final division floors. Underflow in
    ///      `a - s` is impossible: `disc <= a^2` exactly, so `s <= a`. Outside the sane domain
    ///      (inputs near 2^128) checked math reverts; `pR = 0` reverts on the division.
    function optimalR(uint256 xR, uint256 yF, uint256 pR, uint256 dF) internal pure returns (uint256) {
        uint256 m = (pR * xR) / 1e18;
        uint256 a = dF + yF + m;
        uint256 d = yF + m > dF ? yF + m - dF : dF - yF - m;
        uint256 disc = d * d + 4 * yF * dF;
        uint256 s = sqrt(disc);
        if (s * s < disc) s++;
        return ((a - s) * 1e18) / (2 * pR);
    }

    /// @notice Integer square root of `x`, floored: the greatest `r` such that `r * r <= x`.
    /// @dev Babylonian iteration from above: the initial guess `x/2 + 1` bounds `sqrt(x)` for
    ///      `x >= 4` (AM-GM), every iterate stays an upper bound, and the sequence strictly
    ///      decreases until it crosses the floor, at which point the loop exits with the
    ///      previous iterate - the floor. `x < 4` short-circuits (0 -> 0, else 1).
    function sqrt(uint256 x) internal pure returns (uint256 z) {
        if (x < 4) return x == 0 ? 0 : 1;
        z = x;
        uint256 y = x / 2 + 1;
        while (y < z) {
            z = y;
            y = (x / y + y) / 2;
        }
    }
}
