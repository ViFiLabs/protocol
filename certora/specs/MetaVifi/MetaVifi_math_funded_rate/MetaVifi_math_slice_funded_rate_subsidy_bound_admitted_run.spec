// Entry file for the mint from above rule, its arguments as fundedR's one caller shapes them. Own file: that premise.

import "MetaVifi_math_slice_funded_rate_subsidy_bound.spec";
import "../setup/math/MetaVifi_math_slice_funded_rate_admitted_definitions.spec";

// The slice's bounds word for word, then the amount and the budget as CoreLib.fundedR passes them, so a
// counterexample does not start from arguments no mint passes.
override function requireMathSliceFundedR(uint256 deltaU, uint256 lam, uint256 budget) {
    require(deltaU <= MAX_INPUT_MATH_SLICE() && lam <= MAX_INPUT_MATH_SLICE() && budget <= MAX_INPUT_MATH_SLICE(),
        "UNSAFE: the amount, the funding rate and the headroom fit 128 bits");
    requireMathSliceFundedRAsCalled(deltaU, lam, budget);
}

// NOTE: The rule as written, over the setup above.
use rule utMvAMintFromAboveTheOracleRateIssuesNoMoreRedemptionThanHoldsIt;
