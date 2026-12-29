// What an expansion can return from at the parked fiat step's start. Own file: the reach beside the bracket run.

import "MetaVifi_valid_state.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";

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

// --- reachability ---

// MV-RC-262: from the start the parked fiat invariant's expansion step takes, an expansion can return.
// NOTE: The step's own start and call with the invariant's assert left out; mulDiv bracketed as in the run.
rule rcMvAnExpansionReturnsFromTheParkedFiatStepStart(env e, env eFunc, method f, calldataarg args)
filtered { f -> f.selector == sig:expansion(bytes32, int256, address, bytes).selector } {
    SETUP_CORE_MV(e, eFunc);
    requireInvariant listedCurrencyRegistered(e);
    requireInvariant registeredCurrencyListed(e);
    requireInvariant parkedFiatHeld(e);

    f(eFunc, args);

    satisfy(true, "the expansion returns from the step's start");
}
