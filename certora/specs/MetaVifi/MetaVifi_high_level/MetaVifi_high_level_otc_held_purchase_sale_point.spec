// The desk buys back fiat tokens a caller has held for 53 days. Own file: its first rule is expected to fail.

import "../setup/otc/MetaVifi_fresh_desk_exact_payer_definitions.spec";
import "../setup/otc/MetaVifi_held_purchase_sale_cuts.spec";
import "../setup/core/MetaVifi_real_whole_start_definitions.spec";

// PROVER: only a sale the desk leaves unfilled exits through the pool, and both rules here count whole fills only
methods {
    function VARQLib._vpammExit(address, mapping(bytes32 => uint256) storage, DataTypes.Currency storage, bytes32,
        uint256, bytes calldata, uint256) internal returns (uint256) => NONDET;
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

// MV-HL-67b: buying fiat tokens and later selling them to the desk returns no profit.
// UNSAFE: one currency after one outside sale and one purchase held for 53 days, all of it sold to the desk.
rule hlMvBuyingFiatAndLaterSellingItToTheDeskReturnsNoProfit(env e, bytes32 id, bytes data) {
    setupMvHeldPurchaseSale(e, id, data);
    mvDeskNeverFilled(e, id);
    mvRealWholeStart(false);

    uint256 fiatSold;
    uint256 usdcOut;
    fiatSold, usdcOut = _MetaVifi.contraction(e, id, -11183272844322206468826221, e.msg.sender, data);
    require(ghostMvOneCurrencyHU256 == MV_HELD_HUB_AFTER_FILL(),
        "UNSAFE: drops a sale the desk fills in part or not at all; the start leaves none");

    assert(to_mathint(usdcOut) <= MV_HELD_USDC_SPENT(), "the desk pays the caller at most the 8,000 USDC it had spent");
}

// --- reachability ---

// MV-RC-64b: after a long wait, the desk can buy all the fiat tokens a caller bought.
// UNSAFE: one currency after one outside sale and one purchase held for 53 days.
rule rcMvTheDeskCanBuyAllTheFiatACallerBoughtAfterALongWait(env e, bytes32 id, bytes data) {
    setupMvHeldPurchaseSale(e, id, data);
    mvDeskNeverFilled(e, id);
    mvRealWholeStart(false);
    require(e.block.number == 56461326, "SCOPE: the deployment chain's newest block at the sale's second");

    uint256 fiatSold;
    uint256 usdcOut;
    fiatSold, usdcOut = _MetaVifi.contraction(e, id, -11183272844322206468826221, e.msg.sender, data);

    satisfy(to_mathint(fiatSold) == MV_HELD_FIAT() && to_mathint(usdcOut) == MV_HELD_USDC_FROM_DESK()
        && ghostMvOneCurrencyHU256 == MV_HELD_HUB_AFTER_FILL()
        && ghostMvOneCurrencyZF256 == MV_HELD_PARKED_FIAT() + MV_HELD_FIAT(),
        "the desk pays 8,030.81 USDC from its hub for the whole 11,183,272.84 fiat tokens");
}
