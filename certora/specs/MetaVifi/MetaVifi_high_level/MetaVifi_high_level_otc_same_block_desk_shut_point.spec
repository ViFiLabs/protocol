// The purchase after a sale in the same block, with the desk shut. Own file: it needs the mint its neighbour cuts.

import "../setup/otc/MetaVifi_same_block_desk_fill_cuts.spec";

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

// MV-RC-56d: with the desk shut, the same purchase can give 139,226.59 fiat tokens.
// UNSAFE: one currency after one sale in the same block, and one purchase of 100 USDC; we lose other starts
rule rcMvTheSamePurchaseWithTheDeskShutCanGiveMoreTokens(env e, bytes32 id, bytes data) {
    setupMvSameBlockPurchase(e, id, 0, data);

    uint256 usdcIn;
    uint256 ftOut;
    usdcIn, ftOut = _MetaVifi.expansion(e, id, -100000000, e.msg.sender, data);
    mvSameBlockPoolAnswers();

    satisfy(to_mathint(usdcIn) == MV_SAME_BLOCK_USDC_IN() && to_mathint(ftOut) == MV_SAME_BLOCK_FIAT_WITHOUT_DESK()
        && ghostMvOneCurrencyHU256 == 0 && ghostMvOneCurrencySU256 == 100198800000,
        "the whole 99.8 USDC mints and the pool pays its part");
}
