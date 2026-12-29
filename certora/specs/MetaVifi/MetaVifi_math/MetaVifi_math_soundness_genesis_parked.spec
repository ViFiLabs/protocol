// The real construct against the parked fiat the genesis lane's factory model restates. Own file: it checks a model.

import "MetaVifi_math_slice.spec";

// --- soundness ---

// MV-UT-50: construct parks exactly the fiat it mints less the vpAMM seed and the Issuer's fiat.
// NOTE: In the genesis lane this is the factory model's TRUSTED restatement.
rule utMvGenesisParksTheMintLessThePoolSeedAndTheIssuer(env e, uint256 provisionWad, uint256 oR, uint256 iR,
    uint256 zeta) {
    requireMathSliceConstruct(provisionWad, oR, iR, zeta);
    uint256 xR;
    uint256 f0;
    uint256 yF;
    uint256 wF;
    uint256 zF;
    uint256 cU;
    xR, f0, yF, wF, zF, cU = _MetaVifiMath.construct(e, provisionWad, oR, iR, zeta);

    assert(to_mathint(zF) == f0 - yF - wF,
        "zF is f0 less yF and wF");
}
