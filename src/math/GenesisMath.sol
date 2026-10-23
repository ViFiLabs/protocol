// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";

/// @notice Genesis as CM section 5.8 Definition 10 defines it, as pure arithmetic.
/// @dev The seeding rule that matters is `Y_F = I_R * X_R`: the pool opens at the
/// PARALLEL price, not at O_R. Seeding at O_R instead implies a premium equal to the
/// official rate and an infeasible Z_F, which is a genesis canon rightly refuses.
library GenesisMath {
    uint256 internal constant WAD = 1e18;

    /// @dev Canon's canonical Issuer share: the 90/10 provision split.
    uint256 internal constant IOTA = 0.1e18;

    /// @dev Errata E-10: a zero premium seeds Y_F = 0 and the pool cannot quote.
    error ZeroPremium();

    /// @dev Errata E-10's other door: `I_R > 0` does not guarantee `Y_F > 0` on its own —
    /// `Y_F = I_R * X_R / 1e18` floors, so a 1-wei premium against a dust `X_R` seeds
    /// `Y_F = 0` too, with `ZeroPremium` never firing. Left open, that input reaches
    /// `createCurrency` and only fails deep inside v4's callback, after FT, RT and two
    /// pools have already been deployed.
    error ZeroPoolLeg();

    /// @dev Proposition 7(iii). Canon: a premium this large is "a currency genesis
    /// rightly refuses".
    error Infeasible(uint256 fmr, uint256 ceiling);

    struct Genesis {
        uint256 xR; // X_R = S_R, all seeded (Z_R = 0)
        uint256 f0; // F_0, the whole fiat mint
        uint256 yF; // Y_F, the pool leg
        uint256 wF; // W_F, the Issuer obligation
        uint256 zF; // Z_F, parked
        uint256 cU; // C_U, the buffer
    }

    /// @dev `cU` HAS A CONSUMER, WHICH IT ONCE DID NOT: this library
    /// computed `zeta*Delta^gen_U` and `MetaVifi.registerCurrency` ignored it, drawing only
    /// `xR` out of the float and leaving the buffer indistinguishable from free float inside
    /// `aU` — where `maxDraw()` handed it to the float strategy. `registerCurrency` now
    /// books it to that currency's `hU`.
    /// @dev THE FIELD IS NAMED `cU` AND THE VALUE NOW ARRIVES THERE, by the composite
    /// Definition 10 (`core-maths.md:566`) describes: "the buffer arrives by the float-leg
    /// and P6 rows". The float leg books it to `H_U`, P6 moves it on, and `registerCurrency`
    /// runs both in one transaction — so the published genesis state is
    /// `S_U = E_U = Delta^gen_U`, `H_U = 0`, `C_U = zeta*Delta^gen_U`, and the read layer
    /// publishes `cU(id) == g.cU / 1e12` to the unit. `C_U` is read rather than stored there:
    /// canon defines it as `S_U - S_R` (`:72`), outside the four-term escrow.

    function construct(uint256 provisionWad, uint256 oR, uint256 iR, uint256 zeta)
        internal
        pure
        returns (Genesis memory g)
    {
        if (iR == 0) revert ZeroPremium();

        uint256 oneMinusZeta = WAD - zeta;
        g.xR = Math.mulDiv(oneMinusZeta, provisionWad, WAD);
        g.f0 = Math.mulDiv(g.xR, oR, WAD);
        g.yF = Math.mulDiv(iR, g.xR, WAD);
        if (g.yF == 0) revert ZeroPoolLeg();
        g.wF = Math.mulDiv(Math.mulDiv(IOTA, provisionWad, WAD), oR + iR, WAD);
        g.cU = Math.mulDiv(zeta, provisionWad, WAD);

        // `Z_F >= 0` is checked directly as `yF + wF <= f0`, with no division.
        uint256 claims = g.yF + g.wF;
        if (claims > g.f0) {
            revert Infeasible(oR + iR, Math.mulDiv(2 * oR, oneMinusZeta, oneMinusZeta + IOTA));
        }
        g.zF = g.f0 - claims;
    }

    /// @notice The Issuer's genesis USDC stake `U_issuer = iota * Delta^gen_U` (canon's `U_user`), USDC
    /// 6 dp. The float pays the rest of the provision.
    /// @dev Rounds up, so the Issuer pays at least `iota * Delta^gen_U`.
    function issuerUsdc(uint256 provision) internal pure returns (uint256) {
        return Math.mulDiv(IOTA, provision, WAD, Math.Rounding.Ceil);
    }
}
