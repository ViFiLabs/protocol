// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";

/// @notice The two-coin stableswap invariant, solved by Newton's method as Curve's StableSwap does, for
/// the ssAMM's pair: 4*A*(x + y) + D = 4*A*D + D^3/(4*x*y). WAD in, WAD out
library ssAMMMath {
    uint256 internal constant N = 2;
    uint256 internal constant MAX_ITERATIONS = 255;

    /// @notice Newton's method did not settle to within 1 wei in MAX_ITERATIONS steps
    /// @dev Reverts rather than return an unsettled value
    error DidNotConverge();

    /// @notice The inputs to y are too large to compute with: an intermediate value would overflow
    /// @dev y takes the invariant as a free input, so this is how it refuses a pair that no reserves produce
    error OutOfDomain();

    /// @notice Returns the invariant D for reserves x and y at amplification a
    /// @param x One reserve, WAD
    /// @param y The other reserve, WAD
    /// @param a The amplification
    /// @return The invariant, WAD
    function d(uint256 x, uint256 y, uint256 a) internal pure returns (uint256) {
        uint256 s = x + y;
        if (s == 0) return 0;

        uint256 ann = a * N * N;
        uint256 dInvariant = s;
        for (uint256 i = 0; i < MAX_ITERATIONS; i++) {
            // Built as two divisions so no step cubes D directly and overflows.
            uint256 dP = dInvariant;
            dP = Math.mulDiv(dP, dInvariant, x * N);
            dP = Math.mulDiv(dP, dInvariant, y * N);

            uint256 dPrev = dInvariant;
            dInvariant = Math.mulDiv(ann * s + dP * N, dInvariant, (ann - 1) * dInvariant + (N + 1) * dP);

            if (_within1(dInvariant, dPrev)) return dInvariant;
        }
        revert DidNotConverge();
    }

    /// @notice Returns the other reserve that keeps the invariant at dInvariant, given reserve x
    /// @param x The known reserve, WAD
    /// @param dInvariant The invariant to hold, WAD
    /// @param a The amplification
    /// @return The other reserve, WAD
    function y(uint256 x, uint256 dInvariant, uint256 a) internal pure returns (uint256) {
        uint256 ann = a * N * N;

        // The coefficients of the quadratic in y that each Newton step solves.
        uint256 c = dInvariant;
        c = _mulDiv(c, dInvariant, x * N);
        c = _mulDiv(c, dInvariant, ann * N);
        uint256 b = x + dInvariant / ann;

        uint256 yy = dInvariant;
        for (uint256 i = 0; i < MAX_ITERATIONS; i++) {
            uint256 yPrev = yy;
            // yy * yy fits in 256 bits exactly when yy fits in 128.
            if (yy > type(uint128).max) revert OutOfDomain();
            yy = (yy * yy + c) / (2 * yy + b - dInvariant);

            if (_within1(yy, yPrev)) return yy;
        }
        revert DidNotConverge();
    }

    function _within1(uint256 a, uint256 b) private pure returns (bool) {
        return a > b ? a - b <= 1 : b - a <= 1;
    }

    /// @dev Math.mulDiv, but an overflowing result reverts with OutOfDomain instead of a bare panic
    function _mulDiv(uint256 p, uint256 q, uint256 denominator) private pure returns (uint256) {
        (uint256 high,) = Math.mul512(p, q);
        if (high != 0 && denominator <= high) revert OutOfDomain();
        return Math.mulDiv(p, q, denominator);
    }
}
