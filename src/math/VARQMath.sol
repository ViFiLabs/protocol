// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";

/// @notice The sizing maths behind VARQ swaps: the fee gross-up, the funding rule that sizes a mint's
/// redemption-token leg, and the net USDC an exact-out expansion needs. WAD in, WAD out. VARQLib turns
/// these into integer amounts, rounded against the swapper
/// @dev Exact-in and exact-out mints both size the redemption-token leg with fundedR's rule, so the two
/// modes cannot drift apart
library VARQMath {
    /// @notice Returns the least gross amount that leaves at least net after the fee, net/(1 - gamma) rounded up
    /// @dev The fee on the result is the one an exact-in trade of the same gross pays. At a zero fee it is net
    /// @param net The amount the fee must leave, in any fixed-point unit
    /// @param gamma The fee rate, WAD
    /// @return The gross amount, in net's unit
    function grossUp(uint256 net, uint256 gamma) internal pure returns (uint256) {
        return Math.mulDiv(net, 1e18, 1e18 - gamma, Math.Rounding.Ceil);
    }

    /// @notice Returns the RT minted for deltaU, rounded down. Issuance uses lam up to the oracle crossing
    /// or available headroom, then continues at par.
    /// @param deltaU The net dollars issued, WAD
    /// @param lam The pre-trade funding rate, WAD
    /// @param budget The currency's headroom, dollars in WAD, ignored when lam is 1 or below
    /// @param sR The pre-trade redemption-token supply, WAD
    /// @return The redemption tokens, WAD
    function fundedR(uint256 deltaU, uint256 lam, uint256 budget, uint256 sR) internal pure returns (uint256) {
        uint256 funded = Math.min(deltaU, sR);
        if (lam <= 1e18) return deltaU - Math.mulDiv(funded, 1e18 - lam, 1e18, Math.Rounding.Ceil);
        return deltaU + _subsidy(funded, lam, budget);
    }

    function _subsidy(uint256 funded, uint256 lam, uint256 budget) private pure returns (uint256) {
        return Math.min(Math.mulDiv(funded, lam - 1e18, 1e18), budget);
    }

    /// @notice Returns the net USDC u whose expansion yields ftOut fiat tokens, solving
    /// ftOut = u*oR + yF*r/(xR + r), where r is fundedR of u
    /// @dev Rounds up, so u is never below the exact answer. The caller adds one raw unit of padding for
    /// what execution loses
    /// @param ftOut The fiat-token target, WAD
    /// @param oR The reference rate, WAD
    /// @param lam The funding rate, WAD
    /// @param budget The currency's headroom, dollars in WAD, read only when lam is above 1
    /// @param sR The pre-trade redemption-token supply, WAD
    /// @param xR The vpAMM's redemption-token reserve, WAD
    /// @param yF The vpAMM's fiat reserve, WAD
    /// @return u The net USDC, WAD
    function netForFtOut(uint256 ftOut, uint256 oR, uint256 lam, uint256 budget, uint256 sR, uint256 xR, uint256 yF)
        internal
        pure
        returns (uint256 u)
    {
        u = _root(ftOut, oR, lam, 0, xR, yF);
        if (lam > 1e18) {
            uint256 cap = _subsidy(sR, lam, budget);
            if (Math.mulDiv(u, lam - 1e18, 1e18, Math.Rounding.Ceil) > cap) {
                // The applicable input is the larger root because the subsidy is capped.
                u = Math.max(u, _root(ftOut, oR, 1e18, cap, xR, yF));
            }
        } else if (lam < 1e18 && u > sR) {
            // Solve for the remainder at par from the virtual reserves at the crossing.
            uint256 rAtCrossing = Math.mulDiv(sR, lam, 1e18);
            uint256 xAfter = xR + rAtCrossing;
            uint256 fAtCrossing = Math.mulDiv(sR, oR, 1e18) + Math.mulDiv(yF, rAtCrossing, xAfter);
            if (ftOut > fAtCrossing) {
                uint256 yAfter = Math.mulDiv(yF, xR, xAfter);
                u = Math.min(u, sR + _root(ftOut - fAtCrossing, oR, 1e18, 0, xAfter, yAfter));
            }
        }
    }

    /// @dev The positive root of the expansion curve for one funding branch, in WAD, rounded up: every
    /// rounding step can only raise it. Uses the form that avoids cancellation when the linear term is
    /// non-negative
    function _root(uint256 f, uint256 o, uint256 l, uint256 bud, uint256 x, uint256 y) private pure returns (uint256) {
        uint256 w = x + bud;
        uint256 a = Math.mulDiv(o, l, 1e18);
        uint256 bPos = Math.mulDiv(o, w, 1e18) + Math.mulDiv(l, y, 1e18);
        uint256 bNeg = Math.mulDiv(l, f, 1e18, Math.Rounding.Ceil);
        uint256 fw = Math.mulDiv(f, w, 1e18, Math.Rounding.Ceil);
        uint256 yb = Math.mulDiv(y, bud, 1e18);
        uint256 c = fw > yb ? fw - yb : 0;
        if (c == 0) return 0;
        uint256 b = bPos >= bNeg ? bPos - bNeg : bNeg - bPos;
        uint256 root = Math.sqrt(b * b + 4 * a * c);
        if (bPos >= bNeg) return Math.mulDiv(2 * c, 1e18, b + root, Math.Rounding.Ceil);
        return Math.mulDiv(b + root + 1, 1e18, 2 * a, Math.Rounding.Ceil);
    }
}
