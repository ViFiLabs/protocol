/* ── MUTATION MetaVifi #3159 ──────────────────────────────
 * @desc:   an exit is sized by the audited formula, which rounds its square and its root down.
 * @rules:  hlMvAnExitsSizeIsAtMostTheExactSmallerRoot
 * @conf:   certora/confs/MetaVifi/MetaVifi_math_exit/math_slice_exit_root_exact_answers.conf
 * @target: src/math/ExitMath.sol
 * Was:     (optimalR, :30) return _root(exitF, xR, yF, pR);
 * Now:     return Math.mulDiv(exitF + yF + Math.mulDiv(pR, xR, 1e18) - Math.sqrt((Math.mulDiv(exitF + yF + Math.mulDiv(pR, xR, 1e18), exitF + yF + Math.mulDiv(pR, xR, 1e18), 1e18) - 4 * Math.mulDiv(Math.mulDiv(pR, xR, 1e18), exitF, 1e18)) * 1e18), 1e18, 2 * pR);
 * ────────────────────────────────────────────────────────────────────*/
// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {Errors} from "src/utils/Errors.sol";

/// @notice Sizes a holder's exit: how many redemption tokens a fiat amount can buy from the vpAMM and then
/// exercise, with the fiat split between the two legs so all of it is used. WAD in, WAD out
/// @dev The exercise burns fiat and redemption tokens at the protocol rate, so one holder's exit does not
/// move that rate for the holders who stay
library ExitMath {
    /// @dev The bit width each scaled term is kept under before squaring: two squares and a cross term must
    /// fit 256 bits, which leaves 2^120 per term with margin for the sum
    uint256 private constant SQUARE_HEADROOM_BITS = 120;

    /// @notice Returns the redemption tokens x that exitF of fiat buys and exercises, the root below xR of
    /// exitF = yF*x/(xR - x) + x*pR
    /// @dev Rounds down, in the protocol's favour: the result is never above the exact root, and it is what
    /// the holder receives. The root is solved without an early rounding to WAD, so it stays accurate across
    /// the rates the gate admits. Reverts on arithmetic overflow when exitF or yF exceeds about 5.79e58, or
    /// when pR x xR exceeds about 5.8e76
    /// @param exitF The fiat the holder commits, WAD
    /// @param xR The vpAMM's redemption-token reserve, WAD
    /// @param yF The vpAMM's fiat reserve, WAD
    /// @param pR The protocol rate, the price redemption tokens are exercised at, fiat per redemption token, WAD
    /// @return The redemption tokens, WAD
    function optimalR(uint256 exitF, uint256 xR, uint256 yF, uint256 pR) internal pure returns (uint256) {
        if (pR == 0) revert Errors.ExitMath__ZeroRate();
        if (exitF == 0) return 0;
        return Math.mulDiv(exitF + yF + Math.mulDiv(pR, xR, 1e18) - Math.sqrt((Math.mulDiv(exitF + yF + Math.mulDiv(pR, xR, 1e18), exitF + yF + Math.mulDiv(pR, xR, 1e18), 1e18) - 4 * Math.mulDiv(Math.mulDiv(pR, xR, 1e18), exitF, 1e18)) * 1e18), 1e18, 2 * pR); // MUTATION: the quadratic solved directly in place of _root, its WAD-floored discriminant times 1e18 under the square root
    }

    /// @notice The same root as optimalR, reporting a zero rate as ok == false instead of reverting
    /// @dev For callers that must not revert on an exit that cannot be sized. It still reverts on arithmetic
    /// overflow, as optimalR does, under the same limits
    /// @param exitF The fiat the holder commits, WAD
    /// @param xR The vpAMM's redemption-token reserve, WAD
    /// @param yF The vpAMM's fiat reserve, WAD
    /// @param pR The protocol rate, fiat per redemption token, WAD
    /// @return ok False when pR is zero
    /// @return r The redemption tokens, WAD; zero when ok is false
    function tryOptimalR(uint256 exitF, uint256 xR, uint256 yF, uint256 pR) internal pure returns (bool ok, uint256 r) {
        if (pR == 0) return (false, 0);
        if (exitF == 0) return (true, 0);
        return (true, _root(exitF, xR, yF, pR));
    }

    /// @dev The smaller root of the exit equation, x = 2*exitF*xR / (exitF + yF + pR*xR + sqrt(D)) with
    /// D = (exitF - pR*xR)^2 + yF*(yF + 2*exitF + 2*pR*xR). The three terms are held at 1e18 scale and shifted
    /// right by a common amount so the square fits 256 bits. Every shifted term and the square root round up,
    /// so the denominator is never below the exact one and the result never above the exact root.
    function _root(uint256 exitF, uint256 xR, uint256 yF, uint256 pR) private pure returns (uint256) {
        uint256 e18 = exitF * 1e18;
        uint256 y18 = yF * 1e18;
        uint256 a18 = pR * xR;
        (uint256 sum, uint256 shift) = _shiftedDenominator(e18, y18, a18);
        uint256 x = Math.mulDiv(2 * e18, xR, sum * (1 << shift));
        // The root lies strictly below xR; clamp a rounding excess to the largest reserve the exit can take.
        return x < xR ? x : (xR == 0 ? 0 : xR - 1);
    }

    /// @dev The denominator exitF + yF + pR*xR + sqrt(D) at 1e18 scale, divided by 2^shift with every term and
    /// the square root rounded up, and that shift. Kept apart from _root so that neither function holds more
    /// values than the stack can reach when the code is compiled without the IR pipeline.
    function _shiftedDenominator(uint256 e18, uint256 y18, uint256 a18)
        private
        pure
        returns (uint256 sum, uint256 shift)
    {
        uint256 largest = Math.max(e18, Math.max(y18, a18));
        // Each term must stay below 2^SQUARE_HEADROOM_BITS after the shift so that D below fits 256 bits.
        shift = (largest >> SQUARE_HEADROOM_BITS) == 0 ? 0 : Math.log2(largest >> SQUARE_HEADROOM_BITS) + 1;
        uint256 e = _shiftUp(e18, shift);
        uint256 y = _shiftUp(y18, shift);
        uint256 a = _shiftUp(a18, shift);
        uint256 diff = e > a ? e - a : a - e;
        uint256 d = diff * diff + y * (y + 2 * e + 2 * a);
        sum = e + y + a + Math.sqrt(d, Math.Rounding.Ceil);
    }

    /// @dev value / 2^shift rounded up
    function _shiftUp(uint256 value, uint256 shift) private pure returns (uint256) {
        return (value >> shift) + ((value & ((1 << shift) - 1)) == 0 ? 0 : 1);
    }
}
