// The reach of a close that follows an epoch's pricing. Own file: its scene runs the core's real libraries.

import "../setup/VifiUSDC_LinkedMetaVifi_close_share_price_point_definitions.spec";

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

// --- reachability ---

// UM-RC-21: an epoch can be priced, then a co-signed currency closed, from the genesis books.
rule rcUmAnEpochIsPricedAndThenTheCurrencyCloses(env ePrice, env eCosign, env eClose, bytes32 id) {
    setupCloseAfterPricing(ePrice, eCosign, eClose, id);
    uint64 epoch = 1;

    _VifiUSDC.fulfillEpoch(ePrice);
    mathint priceStruck = ghostVuEpochPE256[epoch];

    _MetaVifi.cosignTermination(eCosign, id);
    _MetaVifi.declareTermination(eClose, id);

    satisfy(ghostMvOneCurrencyTerminated && priceStruck == UM_PRICE_STRUCK_AT_GENESIS()
        && to_mathint(_VifiUSDC.sharePrice(eClose)) == UM_PRICE_AFTER_GENESIS_CLOSE(),
        "all three calls return and both prices are the code's own figures");
}
