// A genesis debits the float at most nine tenths of the provision. Own file: by topic only; it could join math_slice_genesis.

import "MetaVifi_math_slice.spec";

// MV-UT-100: a genesis debits the float at most nine tenths of the provision and less than two units below it.
rule utMvAGenesisDebitsNineTenthsOfTheProvisionWithinTwoUnits(env e, uint256 provision, uint256 oR, uint256 iR,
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
