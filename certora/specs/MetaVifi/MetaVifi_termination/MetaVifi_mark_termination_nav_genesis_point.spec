// The vault's nav around a termination declared the day a currency is registered. Own file: it runs the real libraries.

import "../setup/termination/MetaVifi_declare_nav_genesis_point_definitions.spec";
import "../setup/core/MetaVifi_real_whole_start_no_factory_definitions.spec";

// The PoolManager model's removal tie is off on this runner: the pull runs as written, bounded by what the model pays.
override function pmCoreRemovalBeforeCVL(address caller, address currency0, address currency1, mathint liquidityDelta)
    returns bool {
    return false;
}

// PROVER: the same integer as the shared mulDivRoundingCVL, bracketed by products instead of / and %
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

// --- high_level ---

// MV-HL-75d: at the genesis books, a termination moves the vault's nav by under 0.000001 USDC.
// UNSAFE: one currency the day it is registered, with no venue listed.
rule hlMvATerminationAtOnePinnedPointOfOneCurrencyKeepsTheVaultsNav(env e, bytes32 id) {
    setupDeclareNavAtGenesis(e, id);
    mvRealWholeStartNoFactory(false);

    mathint navBefore = _MetaVifi.nav(e);

    _MetaVifi.declareTermination(e, id);

    mathint navAfter = _MetaVifi.nav(e);
    assert(navAfter < navBefore + 10^12 && navBefore < navAfter + 10^12,
        "the nav read after the close stays within 10^12 of the nav read before it");
}

// --- reachability ---

// MV-RC-100a: at the genesis books, a keeper can terminate a currency between two reads of nav.
// NOTE: Its run answers the close's pool pull with zero. By hand, the real pull gives the same nav before and after.
// UNSAFE: the example has its mark and pool pull answered, not run; we lose their reverts
rule rcMvATerminationAtOnePinnedPointOfOneCurrencyGoesThrough(env e, bytes32 id) {
    setupDeclareNavAtGenesis(e, id);
    mvRealWholeStartNoFactory(false);

    mathint navBefore = _MetaVifi.nav(e);

    _MetaVifi.declareTermination(e, id);

    mathint navAfter = _MetaVifi.nav(e);
    satisfy(ghostMvOneCurrencyTerminated && navBefore == MV_NAV_BEFORE_GENESIS_CLOSE()
        && navAfter == MV_NAV_AFTER_GENESIS_CLOSE(),
        "the currency is terminated and both reads give the code's own figures");
}
