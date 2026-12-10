// grossUp returns the least gross whose net is the net asked. Own file: by topic only; it could join math_slice_genesis.

import "MetaVifi_math_slice.spec";

// MV-UT-107: grossUp returns the least gross whose net after the rounded-up fee is exactly the net asked.
rule utMvGrossUpIsTheLeastGrossWhoseNetIsExact(env e, uint256 net, uint256 gamma) {
    requireMathSliceGrossUp(net, gamma);

    uint256 gross = _MetaVifiMath.grossUp(e, net, gamma);

    mathint fee = (gross * gamma + WAD() - 1) / WAD();
    mathint feeBelow = gross > 0 ? ((gross - 1) * gamma + WAD() - 1) / WAD() : 0;
    assert(gross - fee == net && (gross == 0 || (gross - 1) - feeBelow < net),
        "no smaller gross covers the net, and this one leaves it exactly");
}
