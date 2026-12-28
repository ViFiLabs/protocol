// What construct mints, debits, stakes and refuses at genesis, and grossUp's least gross. Own file: by topic only.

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

// MV-HL-24: construct's Issuer fiat is a tenth of the provision at rate plus premium, rounded down.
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

// MV-RV-131: construct refuses a genesis whose vpAMM FT side rounds to zero.
// NOTE: In the genesis lane this is the factory model's TRUSTED restatement.
rule rvMvGenesisRefusesAZeroPoolLeg(env e, uint256 provisionWad, uint256 oR, uint256 iR, uint256 zeta) {
    requireMathSliceConstruct(provisionWad, oR, iR, zeta);
    mathint xR = (WAD() - zeta) * provisionWad / WAD();
    bool zeroLeg = iR * xR < WAD();

    _MetaVifiMath.construct@withrevert(e, provisionWad, oR, iR, zeta);
    bool reverted = lastReverted;

    assert(zeroLeg => reverted, "a pool seed that floors to zero stops construct");
}

// MV-HL-25: construct opens the vpAMM at the premium, its FT seed rounded down.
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

// MV-HL-223: a genesis debits the float nine tenths of the provision, or under two units less.
rule hlMvAGenesisDebitsNineTenthsOfTheProvisionWithinTwoUnits(env e, uint256 provision, uint256 oR, uint256 iR,
    uint256 zeta)
{
    requireMathSliceIssuerUsdc(provision);
    uint256 provisionWad = require_uint256(provision * 10^12);
    requireMathSliceConstruct(provisionWad, oR, iR, zeta);
    uint256 xR;
    uint256 f0;
    uint256 yF;
    uint256 wF;
    uint256 zF;
    uint256 cU;
    xR, f0, yF, wF, zF, cU = _MetaVifiMath.construct(e, provisionWad, oR, iR, zeta);
    uint256 stake = _MetaVifiMath.issuerUsdc(e, provision);

    mathint debit = xR / 10^12 + cU / 10^12 - stake;
    assert(10 * debit <= 9 * provision && 10 * debit > 9 * provision - 20,
        "the float pays nine tenths of the provision, at most two units less");
}

// MV-HL-227: grossUp returns the least gross that leaves exactly the net asked after the fee.
rule hlMvGrossUpIsTheLeastGrossWhoseNetIsExact(env e, uint256 net, uint256 gamma) {
    requireMathSliceGrossUp(net, gamma);

    uint256 gross = _MetaVifiMath.grossUp(e, net, gamma);

    mathint fee = (gross * gamma + WAD() - 1) / WAD();
    mathint feeBelow = gross > 0 ? ((gross - 1) * gamma + WAD() - 1) / WAD() : 0;
    assert(gross - fee == net && (gross == 0 || (gross - 1) - feeBelow < net),
        "no smaller gross covers the net, and this one leaves it exactly");
}

// MV-HL-306: a genesis stake covers the Issuer's fiat at the mark's divisor, within one unit.
// NOTE: rho is the pool's opening price as the marks read it, not computed here; pR is the genesis supplies' floor.
// UNSAFE: the provision is at most 10^12 dollars; we lose larger ones
// UNSAFE: the reference rate is above 1 and below 100,000; we lose rates outside
// UNSAFE: we assume the pool opens at most two wei below the premium; we lose lower opening prices
rule hlMvAGenesisStakeCoversTheIssuersFiatAtTheMarkDivisor(env e, uint256 provision, uint256 oR, uint256 iR,
    uint256 zeta, uint256 rho)
{
    requireMathSliceIssuerUsdc(provision);
    require(provision <= 10^18, "UNSAFE: a provision under 10^12 dollars");
    require(oR > 10^18 && oR < 10^23, "UNSAFE: oR inside the oracle gate's admitted band");
    uint256 provisionWad = require_uint256(provision * 10^12);
    requireMathSliceConstruct(provisionWad, oR, iR, zeta);
    uint256 xR;
    uint256 f0;
    uint256 yF;
    uint256 wF;
    uint256 zF;
    uint256 cU;
    xR, f0, yF, wF, zF, cU = _MetaVifiMath.construct(e, provisionWad, oR, iR, zeta);
    uint256 stake = _MetaVifiMath.issuerUsdc(e, provision);

    // the protocol rate at genesis, the fiat minted over the redemption tokens minted, rounded down
    mathint pR;
    require(pR * xR <= f0 * 10^18 && f0 * 10^18 < (pR + 1) * xR, "SAFE: binds the floor of f0 over xR");
    require(rho + 2 >= to_mathint(iR), "UNSAFE: rho opens within two wei of the premium");
    mathint divisor = pR + rho;

    assert(wF * 10^18 <= divisor * (stake * 10^12 + 10^12 - 4),
        "the stake covers the Issuer's fiat less one unit");
}

// MV-HL-213: the Issuer's genesis USDC stake is never below a tenth of the provision.
rule hlMvTheIssuersStakeIsNeverBelowATenthOfTheProvision(env e, uint256 provision) {
    uint256 stake = _MetaVifiMath.issuerUsdc(e, provision);

    assert(10 * stake >= provision, "ten times the stake covers the whole provision");
}
