// Entry file for the raise's pro-rata rule over the AYC cap order slice's admitted start. Own file: that premise.

import "MetaVifi_ayc_cap_slice_raise_pro_rata.spec";
import "../setup/venues/MetaVifi_ayc_cap_slice_raise_pro_rata_reach_admitted_definitions.spec";

// PROVER: the same integer as the floor's mulDivRoundingCVL, bracketed by products instead of / and %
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
    uint256 result;
    require(roundingUp
        ? (result * denominator >= product && (result - 1) * denominator < product)
        : (result * denominator <= product && (result + 1) * denominator > product),
        "SAFE: binds the quotient, the one integer the two products bracket");
    return result;
}

// The slice's setup word for word, then the scene's start, so a counterexample does not start from a venue
// listAdapter refuses.
override function setupMvAycCapOrderSlice(env e) {
    setupEnv(e);
    setupERC20();
    address token = _AycOrder.usdcTokenOf();
    setupAycVenues(_AycOrder, token);
    require(token != _AycOrder, "SCOPE: USDC is a token of its own, not the core");
    requireAycOrderAdmittedStart(e);
}

// NOTE: The rule as written, over the setup above.
use rule utMvARaiseOverTwoTrustedVenuesLowersEachByItsShareWithinOneUnit;
