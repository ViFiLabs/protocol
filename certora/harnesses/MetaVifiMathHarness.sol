// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import { VARQMath } from "src/math/VARQMath.sol";
import { ExitMath } from "src/math/ExitMath.sol";
import { GenesisMath } from "src/math/GenesisMath.sol";

// The core's three pure maths libraries on a scene of their own, so their laws are checked over the real
// bodies; every function forwards its arguments unchanged and holds no state.
contract MetaVifiMathHarness {
    // VARQMath.grossUp is internal.
    function grossUp(uint256 net, uint256 gamma) external pure returns (uint256) {
        return VARQMath.grossUp(net, gamma);
    }

    // VARQMath.fundedR is internal.
    function fundedR(uint256 deltaU, uint256 lam, uint256 budget, uint256 sR) external pure returns (uint256) {
        return VARQMath.fundedR(deltaU, lam, budget, sR);
    }

    // VARQMath.netForFtOut is internal.
    function netForFtOut(uint256 ftOut, uint256 oR, uint256 lam, uint256 budget, uint256 sR, uint256 xR, uint256 yF)
        external
        pure
        returns (uint256)
    {
        return VARQMath.netForFtOut(ftOut, oR, lam, budget, sR, xR, yF);
    }

    // ExitMath.optimalR is internal.
    function optimalR(uint256 exitF, uint256 xR, uint256 yF, uint256 pR) external pure returns (uint256) {
        return ExitMath.optimalR(exitF, xR, yF, pR);
    }

    // GenesisMath.construct is internal; the struct it returns is flattened for CVL.
    function construct(uint256 provisionWad, uint256 oR, uint256 iR, uint256 zeta)
        external
        pure
        returns (uint256 xR, uint256 f0, uint256 yF, uint256 wF, uint256 zF, uint256 cU)
    {
        GenesisMath.Genesis memory g = GenesisMath.construct(provisionWad, oR, iR, zeta);
        return (g.xR, g.f0, g.yF, g.wF, g.zF, g.cU);
    }

    // GenesisMath.issuerUsdc is internal.
    function issuerUsdc(uint256 provision) external pure returns (uint256) {
        return GenesisMath.issuerUsdc(provision);
    }
}
