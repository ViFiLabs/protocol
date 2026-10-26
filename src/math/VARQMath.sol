// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";

/// @notice The closed forms behind VARQ's exact-out swaps (vificore-tech-spec section 13, D121 and
/// D122), and I2's funding rule that both swap modes size the R leg with. WAD in, WAD out; no
/// Uniswap, no tokens, no storage. `VARQLib` is the caller that turns these into integer amounts,
/// rounded against the swapper.
/// @dev Exact-in never calls the closed forms: its maths is today's, unchanged. It does call
/// `fundedR`, which is `_fundedR`'s old body moved here unaltered, and `netForFtOut` picks its
/// branch with the same test, so the exact-out sizing and the mint cannot apply different rules.
library VARQMath {
    /// @notice The least gross `g` whose net `g - ceil(g*gamma)` is at least `net`: canon Remark 4's
    /// `Delta_U/(1 - gamma)` in integers, rounded up (D121).
    /// @dev One ceiling and no search, v4's exact-out convention. The fee rounds up, so for an
    /// integer `g` the net is `g - ceil(g*gamma) = floor(g*(1 - gamma))`, and the least `g` with
    /// `floor(g*(1 - gamma)) >= net` is the least with `g*(1 - gamma) >= net`, which is this
    /// ceiling. Its net is `net` to the unit and its fee is exactly `ceil(g*gamma)`, the fee an
    /// exact-in trade of the same gross pays. At `gamma = 0` it is `net` itself.
    /// @param net the amount the fee must leave, any fixed-point unit. @param gamma the fee, WAD.
    function grossUp(uint256 net, uint256 gamma) internal pure returns (uint256) {
        return Math.mulDiv(net, 1e18, 1e18 - gamma, Math.Rounding.Ceil);
    }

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

    /// @notice The net USDC, WAD, whose expansion yields `ftOut` of FT: the positive root of D122's
    /// quadratic, on the branch I2 puts it.
    /// @dev The expansion's output is `F(u) = u*O_R + Y_F*Delta_R/(X_R + Delta_R)` with
    /// `Delta_R = lambda*u` until the budget binds and `u + C_U` after. `F` rises strictly in `u`
    /// and is continuous at the threshold, so the branch-A root settles the branch: if it would
    /// spend more than the budget, the target is past the threshold and branch B's root is the
    /// answer. The test is `_fundedR`'s own.
    /// @dev When the test picks branch B it keeps the larger of the two roots. Past the threshold
    /// branch A's curve lies above branch B's, so B's root is the larger; a rounded-up A root
    /// that straddles the threshold while the real root sits just under it keeps A's root. Either
    /// way the answer is at or over the real root.
    /// @dev ROUNDS UP. Every term moves `u` up or stays exact, so `u` is never under the real
    /// root of the curve it is given, and the caller's one raw unit of padding covers what
    /// execution loses against that curve (D122's padding lemma).
    /// @param ftOut the FT target, WAD. @param oR `O_R`, WAD. @param lam `lambda`, WAD.
    /// @param budget `C_U` in WAD, read only at `lam > 1`. @param xR the vpAMM's R reserve, WAD.
    /// @param yF the vpAMM's F reserve, WAD.
    function netForFtOut(uint256 ftOut, uint256 oR, uint256 lam, uint256 budget, uint256 xR, uint256 yF)
        internal
        pure
        returns (uint256 u)
    {
        u = _root(ftOut, oR, lam, 0, xR, yF); // branch A: Delta_R = lambda*u
        if (lam > 1e18 && Math.mulDiv(u, lam, 1e18) - u > budget) {
            u = Math.max(u, _root(ftOut, oR, 1e18, budget, xR, yF)); // branch B: Delta_R = u + C_U
        }
    }

    /// @dev The positive root of `O*l*u^2 + [O*W + l*(Y - F)]*u + (Y*B - F*W) = 0`, `W = X + B`,
    /// which is `F(u) = u*O + Y*(l*u + B)/(X + B + l*u)` multiplied out. Every coefficient is a
    /// WAD real, so `b^2` and `4ac` share the scale `1e36` and the square root returns to WAD.
    /// @dev `c < 0` on both branches (on B because the target lies past the threshold), so with
    /// `a > 0` there is exactly one positive root. It is taken as `2|c|/(b + sqrt(D))` when
    /// `b >= 0`, which avoids the cancellation `-b + sqrt(D)` suffers, and directly otherwise.
    /// @dev Rounding: `a` and the positive part of `b` floor, the negative part of `b` and `|c|`
    /// ceil, the root division ceils, and the `b < 0` branch adds one to the floored square root.
    /// Each of these can only raise `u`.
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
