// The reverse clip's rule with mulDiv's quotients answered freely, alike for alike inputs. Own file: those answers.

import "MetaVifi_otc_reverse_clip.spec";

// One quotient per input and rounding, the same each time the clip or the rule asks for it.
persistent ghost ghostOtcClipQuotient(uint256, uint256, uint256, bool) returns uint256;

// NOTE: The rule as written; the quotients cover every value the code returns, so a pass holds for the exact ones,
// while a counterexample's quotients are checked against the exact integers before it is read.
use rule utMvAReverseFillPastTheBandsTopIsCutIntoTheBand;

// PROVER: mulDiv's refusals as the library has them, then one quotient per input, inside every quotient's brackets
override function mulDivRoundingCVL(mathint numerator, mathint multiplier, mathint denominator, bool roundingUp)
    returns uint256
{
    ghostMathHits = ghostMathHits + 1;
    if (denominator == 0) {
        revert("mulDiv divides by zero");
    }
    mathint product = numerator * multiplier;
    // the quotient past 256 bits reverts, as the library does
    if (roundingUp ? product > max_uint256 * denominator : product >= (max_uint256 + 1) * denominator) {
        revert("mulDiv overflows 256 bits");
    }
    uint256 result = ghostOtcClipQuotient(require_uint256(numerator), require_uint256(multiplier),
        require_uint256(denominator), roundingUp);
    require(multiplier <= denominator => result <= numerator,
        "SAFE: x * y / z, rounded either way, is at most x where y is at most z");
    require(!roundingUp && multiplier < denominator && numerator > 0 => result < numerator,
        "SAFE: x * y / z rounded down is below a nonzero x where y is below z");
    return result;
}
