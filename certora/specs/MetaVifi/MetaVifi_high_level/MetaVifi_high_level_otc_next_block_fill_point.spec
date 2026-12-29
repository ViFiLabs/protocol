// The desk's fill a block after a sale, paid with the USDC of that sale. Own file: its first rule is expected to fail.

import "../setup/otc/MetaVifi_fresh_desk_exact_payer_definitions.spec";
import "../setup/otc/MetaVifi_next_block_desk_fill_point_definitions.spec";
import "../setup/core/MetaVifi_real_whole_start_definitions.spec";

// PROVER: only a purchase the desk leaves unfilled mints and swaps, and both rules here count whole fills only
methods {
    function MintLib.mintLegs(DataTypes.Currency storage, bytes32, uint256) internal returns (uint256, uint256)
        => NONDET;
    function VARQLib.swapRForF(address, DataTypes.Currency storage, uint256) external returns (uint256) => NONDET;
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

// SCOPE: no rent accrued per Guarantor share, beside the desk's zero totals
override function mvDeskNeverFilled(env e, bytes32 id) {
    mvDeskNeverFilledAndNoRent(e, id);
}

// SCOPE: the caller pays exactly what the core asks and gives no other token
override function payVARQCallbackCVL(address payer, address core, bytes32 id, address token, uint256 owed) {
    mvPayExactlyWhatIsOwed(payer, core, id, token, owed);
}

// --- high_level ---

// MV-HL-69b: selling fiat tokens and buying back from the desk gives no more than were sold.
// UNSAFE: one currency after one purchase and its sale, and one purchase a block later the desk fills whole.
// UNSAFE: a purchase the desk fills in part or not at all is dropped; we lose such purchases
rule hlMvSellingFiatAndBuyingBackFromTheDeskGivesNoMoreThanWasSold(env e, bytes32 id, bytes data) {
    setupMvNextBlockPurchase(e, id, data);
    mvDeskNeverFilled(e, id);
    mvRealWholeStart(false);

    uint256 usdcIn;
    uint256 ftOut;
    usdcIn, ftOut = _MetaVifi.expansion(e, id, -7968031999, e.msg.sender, data);
    require(ghostMvOneCurrencyHU256 == MV_NEXT_BLOCK_HUB_AFTER_FILL(),
        "UNSAFE: drops a purchase the desk fills in part or not at all; the start leaves none");

    assert(to_mathint(ftOut) <= MV_NEXT_BLOCK_FIAT_SOLD(),
        "the USDC a holder got a block earlier buys at most what it gave up for it");
}

// --- reachability ---

// MV-RC-66b: the desk can fill a whole purchase paid with the USDC of an earlier sale.
// UNSAFE: one currency after one purchase and its sale, and one purchase a block later.
rule rcMvTheDeskCanFillAWholePurchasePaidByAnEarlierSale(env e, bytes32 id, bytes data) {
    setupMvNextBlockPurchase(e, id, data);
    mvDeskNeverFilled(e, id);
    mvRealWholeStart(false);
    require(e.block.number == 54214926, "SCOPE: the deployment chain's newest block at the purchase's second");

    uint256 usdcIn;
    uint256 ftOut;
    usdcIn, ftOut = _MetaVifi.expansion(e, id, -7968031999, e.msg.sender, data);

    satisfy(to_mathint(usdcIn) == MV_NEXT_BLOCK_USDC_IN() && to_mathint(ftOut) == MV_NEXT_BLOCK_FIAT_FROM_DESK()
        && ghostMvOneCurrencyHU256 == MV_NEXT_BLOCK_HUB_AFTER_FILL()
        && ghostMvOneCurrencyZF256 == MV_NEXT_BLOCK_PARKED_FIAT() - MV_NEXT_BLOCK_FIAT_FROM_DESK(),
        "the desk sells 11,096,752.27 parked fiat tokens for the whole 7,968.03 USDC");
}
