// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";

/// @notice Sizes a holder's exit: how many redemption tokens a fiat amount can buy from the vpAMM and then
/// exercise, with the fiat split between the two legs so all of it is used. WAD in, WAD out
/// @dev The exercise burns fiat and redemption tokens at the protocol rate, so one holder's exit does not
/// move that rate for the holders who stay
library ExitMath {
    /// @notice Rounding left the exit with no real solution, so it cannot be sized
    /// @dev Reverts rather than clamp: a clamped answer would quote an exit that cannot settle
    error NoRealRoot();

    /// @notice The protocol rate is zero, so the exit cannot be sized
    error ZeroRate();

    /// @notice Returns the redemption tokens x that exitF of fiat buys and exercises, the root below xR of
    /// exitF = yF*x/(xR - x) + x*pR
    /// @dev Rounds down, in the protocol's favour: this is what the holder receives
    /// @param exitF The fiat the holder commits, WAD
    /// @param xR The vpAMM's redemption-token reserve, WAD
    /// @param yF The vpAMM's fiat reserve, WAD
    /// @param pR The protocol rate, the price redemption tokens are exercised at, fiat per redemption token, WAD
    /// @return The redemption tokens, WAD
    function optimalR(uint256 exitF, uint256 xR, uint256 yF, uint256 pR) internal pure returns (uint256) {
        if (pR == 0) revert ZeroRate();
        if (exitF == 0) return 0;

        // The linear coefficient, held positive; its sign is applied in the root.
        uint256 b = exitF + yF + Math.mulDiv(pR, xR, 1e18);
        uint256 fourAC = 4 * Math.mulDiv(Math.mulDiv(pR, xR, 1e18), exitF, 1e18);

        uint256 bb = Math.mulDiv(b, b, 1e18);
        if (bb < fourAC) revert NoRealRoot();

        // Scale up by 1e18 before the square root so the result stays WAD.
        uint256 root = Math.sqrt((bb - fourAC) * 1e18);
        return Math.mulDiv(b - root, 1e18, 2 * pR);
    }

    /// @notice The same root as optimalR, reporting a zero rate or a missing real root as ok == false instead of
    /// reverting
    /// @dev For callers that must not revert on an exit that cannot be sized. Kept as its own copy of the maths
    /// so that optimalR, which the core inlines, stays byte for byte as it was. It still reverts on arithmetic
    /// overflow, as optimalR does, for inputs above about 3.4e38
    /// @param exitF The fiat the holder commits, WAD
    /// @param xR The vpAMM's redemption-token reserve, WAD
    /// @param yF The vpAMM's fiat reserve, WAD
    /// @param pR The protocol rate, fiat per redemption token, WAD
    /// @return ok False when pR is zero or rounding left no real root
    /// @return r The redemption tokens, WAD; zero when ok is false
    function tryOptimalR(uint256 exitF, uint256 xR, uint256 yF, uint256 pR) internal pure returns (bool ok, uint256 r) {
        if (pR == 0) return (false, 0);
        if (exitF == 0) return (true, 0);

        // The linear coefficient, held positive; its sign is applied in the root.
        uint256 b = exitF + yF + Math.mulDiv(pR, xR, 1e18);
        uint256 fourAC = 4 * Math.mulDiv(Math.mulDiv(pR, xR, 1e18), exitF, 1e18);

        uint256 bb = Math.mulDiv(b, b, 1e18);
        // This cannot fire for inputs optimalR accepts; it stays so that this function never reverts here
        if (bb < fourAC) return (false, 0);

        // Scale up by 1e18 before the square root so the result stays WAD.
        uint256 root = Math.sqrt((bb - fourAC) * 1e18);
        return (true, Math.mulDiv(b - root, 1e18, 2 * pR));
    }
}
