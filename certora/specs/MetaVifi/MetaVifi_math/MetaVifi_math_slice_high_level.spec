// A mint gives at most one RT per dollar, plus headroom above one. Own file: its own definitions.

import "MetaVifi_math_slice.spec";
import "../setup/math/MetaVifi_math_slice_high_level_definitions.spec";

// MV-HL-01: a mint issues at most one RT per dollar, plus the headroom only when lambda is above one.
rule hlMvMintRedemptionLegCappedByHeadroom(uint256 deltaU, uint256 lam, uint256 budget, uint256 sR) {
    uint256 issued = _MetaVifiMath.fundedR(deltaU, lam, budget, sR);

    mathint subsidyCap = to_mathint(lam) > WAD() ? to_mathint(budget) : 0;
    assert(issued <= deltaU + subsidyCap, "the RT minted stays within the dollars plus the funded subsidy");
}
