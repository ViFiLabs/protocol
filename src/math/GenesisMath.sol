// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {Errors} from "src/utils/Errors.sol";

/// @notice A currency's genesis amounts, as pure arithmetic
library GenesisMath {
    uint256 internal constant WAD = 1e18;

    /// @dev The Issuer's share of the genesis provision, 10%, WAD
    uint256 internal constant IOTA = 0.1e18;

    struct Genesis {
        uint256 xR; // redemption tokens minted, all seeded into the vpAMM
        uint256 f0; // fiat tokens minted
        uint256 yF; // the fiat seeded into the vpAMM
        uint256 wF; // the Issuer's fiat
        uint256 zF; // the fiat left parked in the core
        uint256 cU; // the buffer, in dollars
    }

    /// @notice Splits a genesis provision into the mints, the vpAMM seed, the Issuer's fiat, the parked fiat
    /// and the buffer
    /// @dev The vpAMM opens at the premium, not at the reference rate. The core books the buffer to the
    /// currency's hub and moves it into its escrow in the same transaction
    /// @param provisionWad The genesis provision, dollars in WAD
    /// @param oR The reference rate, fiat per dollar, WAD
    /// @param iR The premium, the vpAMM's opening price, WAD
    /// @param zeta The share of the provision held as the buffer, WAD, below 1
    /// @return g The genesis amounts, WAD
    function construct(uint256 provisionWad, uint256 oR, uint256 iR, uint256 zeta)
        internal
        pure
        returns (Genesis memory g)
    {
        if (iR == 0) revert Errors.GenesisMath__ZeroPremium();

        uint256 oneMinusZeta = WAD - zeta;
        g.xR = Math.mulDiv(oneMinusZeta, provisionWad, WAD);
        g.f0 = Math.mulDiv(g.xR, oR, WAD);
        g.yF = Math.mulDiv(iR, g.xR, WAD);
        if (g.yF == 0) revert Errors.GenesisMath__ZeroPoolLeg();
        g.wF = Math.mulDiv(Math.mulDiv(IOTA, provisionWad, WAD), oR + iR, WAD);
        g.cU = Math.mulDiv(zeta, provisionWad, WAD);

        // The vpAMM seed and the Issuer's fiat must fit inside the mint, or the parked fiat goes negative.
        uint256 claims = g.yF + g.wF;
        if (claims > g.f0) {
            revert Errors.GenesisMath__Infeasible(oR + iR, Math.mulDiv(2 * oR, oneMinusZeta, oneMinusZeta + IOTA));
        }
        g.zF = g.f0 - claims;
    }

    /// @notice Returns the Issuer's genesis USDC stake, its share of the provision
    /// @param provision The genesis provision, USDC 6 dp
    /// @return The stake, USDC 6 dp, rounded up so the Issuer never pays less than its share
    function issuerUsdc(uint256 provision) internal pure returns (uint256) {
        return Math.mulDiv(IOTA, provision, WAD, Math.Rounding.Ceil);
    }
}
