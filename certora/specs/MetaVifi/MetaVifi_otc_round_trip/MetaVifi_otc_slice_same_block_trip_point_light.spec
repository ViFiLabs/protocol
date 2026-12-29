// The desk buys back in one block all the fiat tokens it sold, from one real start. Own file: its lighter scene.

import "../../shared/math.spec";
import "../../shared/tokens/erc20.spec";
import "../../oracle/OracleGate/setup/OracleGate_cvl.spec";
import "../setup/otc/MetaVifi_otc_slice_definitions_same_block_trip_point.spec";
import "../setup/otc/MetaVifi_desk_same_block_trip_light_cuts.spec";
import "../setup/otc/MetaVifi_desk_same_block_trip_light_divisions.spec";

// PROVER: the same integer as the shared mulDivRoundingCVL, from a table of exact quotients or bracketed by products
override function mulDivRoundingCVL(mathint numerator, mathint multiplier, mathint denominator, bool roundingUp)
    returns uint256
{
    ghostMathHits = ghostMathHits + 1;
    if (denominator == 0) {
        revert("mulDiv divides by zero");
    }
    mathint known = mvDeskTripTableQuotient(numerator, multiplier, denominator, roundingUp);
    if (known >= 0) {
        if (known > max_uint256) {
            revert("mulDiv overflows 256 bits");
        }
        return assert_uint256(known);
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

// MV-RC-218e: the desk can buy back in the same block every fiat token it sold.
// NOTE: The rate stays the same: the gate serves a new one an hour after it accepts it, so never between two trades.
// UNSAFE: one currency just after its registration, one 1,000 USDC purchase with its way back; we lose other starts
rule rcMvTheDeskCanBuyBackAllItSoldInItsBlock(env e, bytes32 ccy) {
    setupMvDeskSameBlockTrip(e, ccy);

    uint256 filledIn;
    uint256 ftOut;
    filledIn, ftOut = _OtcSlice.tryForward(e, ccy, 1000000000);
    mathint parkedBetween = _OtcSlice.zFOf(ccy);

    uint256 filledBack;
    uint256 usdcOut;
    filledBack, usdcOut = _OtcSlice.tryReverse(e, ccy, ftOut);

    satisfy(to_mathint(filledIn) == MV_DESK_TRIP_USDC_IN() && to_mathint(ftOut) == MV_DESK_TRIP_FIAT()
        && parkedBetween == MV_DESK_TRIP_PARKED_FIAT() - MV_DESK_TRIP_FIAT()
        && filledBack == ftOut && to_mathint(usdcOut) == MV_DESK_TRIP_USDC_BACK()
        && to_mathint(_OtcSlice.zFOf(ccy)) == MV_DESK_TRIP_PARKED_FIAT() && _OtcSlice.hUOf(ccy) == 0
        && to_mathint(_OtcSlice.qUOf(ccy)) == MV_DESK_TRIP_FEES(),
        "1,392,659.10 fiat tokens go out for 1,000 USDC and all of them come back for 996.004");
}
