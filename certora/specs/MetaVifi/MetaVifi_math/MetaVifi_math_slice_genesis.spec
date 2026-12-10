// What construct mints and refuses at genesis. Own file: by topic only; it could join math_slice_exit_root.

import "MetaVifi_math_slice.spec";

// MV-HL-23: construct mints the FT at the reference rate it is handed, within the floor's rounding.
// NOTE: In the genesis lane this is the factory model's TRUSTED restatement.
rule hlMvGenesisMintsTheFiatLegAtTheReferenceRate(env e, uint256 provisionWad, uint256 oR, uint256 iR, uint256 zeta) {
    requireMathSliceConstruct(provisionWad, oR, iR, zeta);
    uint256 xR;
    uint256 f0;
    uint256 yF;
    uint256 wF;
    uint256 zF;
    uint256 cU;
    xR, f0, yF, wF, zF, cU = _MetaVifiMath.construct(e, provisionWad, oR, iR, zeta);

    assert(f0 * WAD() <= xR * oR && xR * oR < (f0 + 1) * WAD(),
        "f0 is xR at the reference rate, rounded down");
}

// MV-HL-24: construct's Issuer fiat is a tenth of the provision at the rate plus the premium, within its floors.
// NOTE: In the genesis lane this is the factory model's TRUSTED restatement.
rule hlMvGenesisGivesTheIssuerATenthOfTheProvision(env e, uint256 provisionWad, uint256 oR, uint256 iR, uint256 zeta) {
    requireMathSliceConstruct(provisionWad, oR, iR, zeta);
    uint256 xR;
    uint256 f0;
    uint256 yF;
    uint256 wF;
    uint256 zF;
    uint256 cU;
    xR, f0, yF, wF, zF, cU = _MetaVifiMath.construct(e, provisionWad, oR, iR, zeta);

    mathint rate = to_mathint(oR) + to_mathint(iR);
    assert(10 * WAD() * wF <= provisionWad * rate && provisionWad * rate < 10 * WAD() * (wF + 1) + 9 * rate,
        "ten wF equals the provision at oR + iR up to two roundings");
}

// MV-RV-131: construct refuses a genesis whose vpAMM FT side rounds to zero, a zero premium among them.
// NOTE: In the genesis lane this is the factory model's TRUSTED restatement.
rule rvMvGenesisRefusesAZeroPoolLeg(env e, uint256 provisionWad, uint256 oR, uint256 iR, uint256 zeta) {
    requireMathSliceConstruct(provisionWad, oR, iR, zeta);
    mathint xR = (WAD() - zeta) * provisionWad / WAD();
    bool zeroLeg = iR * xR < WAD();

    _MetaVifiMath.construct@withrevert(e, provisionWad, oR, iR, zeta);
    bool reverted = lastReverted;

    assert(zeroLeg => reverted, "a pool seed that floors to zero stops construct");
}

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

// MV-HL-25: construct opens the vpAMM at the premium: its FT seed is its RT seed at the premium.
// NOTE: In the genesis lane this is the factory model's TRUSTED restatement.
rule hlMvGenesisOpensThePoolAtThePremium(env e, uint256 provisionWad, uint256 oR, uint256 iR, uint256 zeta) {
    requireMathSliceConstruct(provisionWad, oR, iR, zeta);
    uint256 xR;
    uint256 f0;
    uint256 yF;
    uint256 wF;
    uint256 zF;
    uint256 cU;
    xR, f0, yF, wF, zF, cU = _MetaVifiMath.construct(e, provisionWad, oR, iR, zeta);

    assert(yF * WAD() <= iR * xR && iR * xR < (yF + 1) * WAD(),
        "yF is xR at the premium, rounded down");
}
