// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";

/// @notice The two-coin stableswap invariant, pure: for n = 2, S = x + y, P = x*y,
/// `A*n^n*S + D = A*D*n^n + D^(n+1)/(n^n*P)`. Solved by Newton's method the way Curve's
/// StableSwap does it, specialised to two coins on purpose -- the ssAMM is always a pair,
/// so this does not generalise to n. WAD in, WAD out; no Uniswap, no tokens, no decimals.
/// The hook (a later task) is the only caller; this file knows nothing about it.
library SsammMath {
    uint256 internal constant N = 2;
    uint256 internal constant MAX_ITERATIONS = 255;

    /// @dev Newton failed to close to within 1 wei inside MAX_ITERATIONS. A solver that
    /// instead returned the half-converged value would fail silently, so this reverts.
    error DidNotConverge();

    /// @notice Solves D from reserves x, y and amplification a. Seeded at S = x + y.
    function d(uint256 x, uint256 y, uint256 a) internal pure returns (uint256) {
        uint256 s = x + y;
        if (s == 0) return 0;

        uint256 ann = a * N * N;
        uint256 dInvariant = s;
        for (uint256 i = 0; i < MAX_ITERATIONS; i++) {
            // D_P = D^3 / (4*x*y), built as two divisions to keep every intermediate
            // product within a single mulDiv rather than cubing D directly.
            uint256 dP = dInvariant;
            dP = Math.mulDiv(dP, dInvariant, x * N);
            dP = Math.mulDiv(dP, dInvariant, y * N);

            uint256 dPrev = dInvariant;
            dInvariant = Math.mulDiv(ann * s + dP * N, dInvariant, (ann - 1) * dInvariant + (N + 1) * dP);

            if (_within1(dInvariant, dPrev)) return dInvariant;
        }
        revert DidNotConverge();
    }

    /// @notice Solves the other reserve from one reserve x, the target dInvariant (D), and
    /// amplification a. Seeded at D, same as the Curve reference this follows.
    function y(uint256 x, uint256 dInvariant, uint256 a) internal pure returns (uint256) {
        uint256 ann = a * N * N;

        // c = D^3 / (4*x*Ann), b = x + D/Ann -- the quadratic y^2 + (b-D)*y - c = 0 in y.
        uint256 c = dInvariant;
        c = Math.mulDiv(c, dInvariant, x * N);
        c = Math.mulDiv(c, dInvariant, ann * N);
        uint256 b = x + dInvariant / ann;

        uint256 yy = dInvariant;
        for (uint256 i = 0; i < MAX_ITERATIONS; i++) {
            uint256 yPrev = yy;
            yy = (Math.mulDiv(yy, yy, 1) + c) / (2 * yy + b - dInvariant);

            if (_within1(yy, yPrev)) return yy;
        }
        revert DidNotConverge();
    }

    function _within1(uint256 a, uint256 b) private pure returns (bool) {
        return a > b ? a - b <= 1 : b - a <= 1;
    }
}
