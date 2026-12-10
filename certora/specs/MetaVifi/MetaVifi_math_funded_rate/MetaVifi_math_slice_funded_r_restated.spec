// The fixed fundedR mints what its restated stand-in returns. Own file: VARQMath_rules, unlike its harness mates.

import "../MetaVifi_math/MetaVifi_math_slice.spec";
import "../../shared/libraries/VARQMath_rules.spec";

// MV-HL-18c: the fixed fundedR issues exactly what the restated summary returns, and never reverts in bounds.
// NOTE: The library runs itself here; the high-level scenes read fundedR through that summary.
rule hlMvTheFixedFundedRIssuesWhatTheRestatedSummaryReturns(env e, uint256 deltaU, uint256 lam, uint256 budget,
    uint256 sR) {
    requireMathSliceFundedR(deltaU, lam, budget);
    require(sR <= MAX_INPUT_MATH_SLICE(), "UNSAFE: the redemption supply fits 128 bits");
    require(e.msg.value == 0, "SCOPE: no ether sent to a pure wrapper");

    uint256 restated = fundedRRuleVARQMathCVL(deltaU, lam, budget, sR);

    uint256 issued = _MetaVifiMath.fundedR@withrevert(e, deltaU, lam, budget, sR);
    bool reverted = lastReverted;

    assert(!reverted && issued == restated, "the fixed library issues the restated summary's amount");
}
