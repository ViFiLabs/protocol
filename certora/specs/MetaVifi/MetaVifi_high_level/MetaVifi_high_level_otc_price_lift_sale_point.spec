// The desk a day after one caller lifts the price inside a transaction. Own file: its first rule is expected to fail.

import "../setup/otc/MetaVifi_fresh_desk_exact_payer_definitions.spec";
import "../setup/otc/MetaVifi_price_lift_sale_point_definitions.spec";
import "../setup/core/MetaVifi_real_whole_start_definitions.spec";

// PROVER: the exit pays from the escrow and never from the hub, the one book the first rule reads
methods {
    function VARQLib._vpammExit(address, mapping(bytes32 => uint256) storage, DataTypes.Currency storage, bytes32,
        uint256 exitF, bytes calldata, uint256) internal returns (uint256) => mvLiftExitCVL(exitF);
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

// MV-HL-67c: one caller's trades in a transaction leave the desk buying the next day.
// UNSAFE: one currency after one transaction of three trades, 1,000,000 FT sold a day later; we lose other starts
rule hlMvOneCallersTradesLeaveTheDeskBuyingTheNextDay(env e, bytes32 id, bytes data) {
    setupMvSaleAfterThePriceLift(e, id, data);
    mvDeskNeverFilled(e, id);
    mvRealWholeStart(false);
    require(ERC20_ACCOUNT_BOUNDS(ghostMvOneCurrencyFt, e.msg.sender),
        "SCOPE: the caller is one of the fiat token's five holders too");

    _MetaVifi.contraction(e, id, -1000000000000000000000000, e.msg.sender, data);

    assert(ghostMvOneCurrencyHU256 < MV_LIFT_HUB(), "the hub pays for part of a holder's sale");
}

// --- reachability ---

// MV-RC-64d: before one caller's trades, the desk can buy a whole sale.
// UNSAFE: one currency after its registration and one hub push, and one sale of 1,000,000 fiat tokens.
rule rcMvTheDeskCanBuyAWholeSaleBeforeOneCallersTrades(env e, bytes32 id, bytes data) {
    setupMvSaleBeforeThePriceLift(e, id, data);
    mvDeskNeverFilled(e, id);
    mvRealWholeStart(false);
    require(e.block.number == 54214926, "SCOPE: the deployment chain's newest block at the sale's second");

    uint256 fiatSold;
    uint256 usdcOut;
    fiatSold, usdcOut = _MetaVifi.contraction(e, id, -1000000000000000000000000, e.msg.sender, data);

    satisfy(to_mathint(fiatSold) == MV_LIFT_SALE() && to_mathint(usdcOut) == MV_LIFT_USDC_FROM_DESK()
        && ghostMvOneCurrencyHU256 == MV_LIFT_HUB_AFTER_FILL()
        && ghostMvOneCurrencyZF256 == MV_LIFT_PARKED_FIAT() + MV_LIFT_SALE(),
        "the hub pays 715.18 USDC for all 1,000,000 fiat tokens");
}
