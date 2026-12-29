// A sale a day after one caller lifts the price, through the core's own exit. Own file: it runs the exit as code.

import "../setup/otc/MetaVifi_price_lift_sale_point_definitions.spec";
import "../setup/core/MetaVifi_real_whole_start_definitions.spec";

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

// MV-RC-64c: after one caller's trades, the desk buys nothing of a sale the next day.
// UNSAFE: one currency after one transaction of three trades, 1,000,000 FT sold a day later; we lose other starts
// UNSAFE: the caller overpays; by reading, no figure rests on it; we lose exact payments
rule rcMvTheDeskBuysNothingOfASaleADayAfterOneCallersTrades(env e, bytes32 id, bytes data) {
    setupMvSaleAfterThePriceLift(e, id, data);
    mvRealWholeStart(false);
    require(e.block.number == 54214926, "SCOPE: the deployment chain's newest block at the sale's second");
    require(ghostOptimalR(1000000000000000000000000, 49984592373000000000333, 3323524152409316277952856,
        1329000000000000000000) == 716097752616270150419,
        "PROVED: exitMathOptimalRForAMillionFiatTokensIsTheCodesSize");

    uint256 fiatSold;
    uint256 usdcOut;
    fiatSold, usdcOut = _MetaVifi.contraction(e, id, -1000000000000000000000000, e.msg.sender, data);
    mvLiftPoolAnswersTheBuyback();

    satisfy(to_mathint(fiatSold) == MV_LIFT_SALE() && to_mathint(usdcOut) == MV_LIFT_USDC_FROM_EXIT()
        && ghostMvOneCurrencyHU256 == MV_LIFT_HUB(),
        "the holder gets 714.67 USDC from the pool's exit and the hub keeps its 20,000 USDC");
}
