// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";

/// @notice Canon's Definition 7: how much R a departing holder's fiat buys, when the fiat is
/// split optimally between purchasing R from the vpAMM and exercising it at `P_R`. WAD in,
/// WAD out; no Uniswap, no tokens, no decimals. The core is the only caller and this file
/// knows nothing about it.
/// @dev WHY A QUADRATIC AND NOT A SWAP. An exit that simply sold fiat into the pool would
/// move `P_R` and charge every remaining holder for one holder's departure. Canon's exit
/// instead splits the committed fiat so that nothing is refunded at the optimum:
///
///     Delta_exit_F  =  Y_F*x/(X_R - x)   +   x*P_R
///                      \___swap leg___/      \_exercise_/
///
/// Multiplying by `(X_R - x)` gives `a*x^2 + b*x + c = 0` with `a = P_R`,
/// `b = -[(Y_F + Delta_exit_F) + P_R*X_R]` and `c = Delta_exit_F*X_R` (using `k = X_R*Y_F`),
/// whose physical root is the amount below. That root is what makes the exit rate-neutral.
library ExitMath {
    /// @dev A FIXED-POINT ARTIFACT, not the mathematical case, and the distinction matters
    /// because it says what a revert here would mean. Canon's Lemma 2 (`core-maths.md:337`)
    /// proves the discriminant is *strictly* positive for every `exitF > 0` against positive
    /// reserves — "no negative-discriminant case exists" — since the two roots straddle the
    /// pole at `X_R`. So this can only fire when the three `mulDiv` floors below drive `b*b`
    /// under `4ac` on reserves small enough for a few wei to matter. It is kept rather than
    /// asserted away because that flooring is real, and it reverts rather than clamping: a
    /// clamped root would quote an exit that cannot settle.
    error NoRealRoot();

    /// @dev `P_R` is zero, so the exercise leg has no price and the quadratic degenerates to
    /// a line. A currency with no fiat supply against its reserve cannot be exited.
    error ZeroRate();

    /// @notice The physical root: R obtained for `exitF` of committed fiat.
    /// @param exitF `Delta^exit_F`, the fiat the holder commits, WAD.
    /// @param xR the pool's R reserve, WAD. @param yF the pool's fiat reserve, WAD.
    /// @param pR `P_R = S_F / S_R`, the exercise price, WAD.
    /// @dev ROUNDS DOWN, and the direction is deliberate: this is what the holder receives,
    /// so the residue stays with the pool. Rounding it up would pay a departing holder a wei
    /// the remaining ones are standing behind -- the same favour-the-protocol rule the
    /// stableswap's own solver follows.
    /// @dev The minus branch is the physical one. The plus branch exceeds `X_R`, which would
    /// empty the pool and divide by zero in the swap leg; canon calls the minus root "the
    /// physical root" for exactly that reason.
    function optimalR(uint256 exitF, uint256 xR, uint256 yF, uint256 pR) internal pure returns (uint256) {
        if (pR == 0) revert ZeroRate();
        if (exitF == 0) return 0;

        // b = (Delta_exit_F + Y_F + P_R*X_R), carried positive; the sign lives in the root.
        uint256 b = exitF + yF + Math.mulDiv(pR, xR, 1e18);
        uint256 fourAC = 4 * Math.mulDiv(Math.mulDiv(pR, xR, 1e18), exitF, 1e18);

        uint256 bb = Math.mulDiv(b, b, 1e18);
        if (bb < fourAC) revert NoRealRoot();

        // sqrt of a WAD quantity is a WAD quantity only after re-scaling: sqrt(z*1e18).
        uint256 root = Math.sqrt((bb - fourAC) * 1e18);
        return Math.mulDiv(b - root, 1e18, 2 * pR);
    }
}
