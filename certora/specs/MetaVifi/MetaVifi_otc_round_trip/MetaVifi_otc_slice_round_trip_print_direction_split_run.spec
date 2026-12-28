// An OTC round trip across one print, the rule and its reach once per direction of the print. Own file: that split.

import "MetaVifi_otc_slice_round_trip_print.spec";

// --- high_level ---

// MV-HL-251b: a full OTC round trip across a falling print within 25% never gains USDC.
// NOTE: One print moves the model's rate within the widest band, in one block.
// UNSAFE: a print within 25%, all the FT sold back; we lose larger prints and part sales
rule hlMvAnOtcRoundTripAcrossAFallingPrintPaysOutNoMoreThanItTook(env e, bytes32 ccy, uint256 usdIn,
    uint256 printRate)
{
    address gate = _OtcSlice.rateSourceOf(ccy);
    mathint rateBefore = ghostOgCvlRate256[gate][ccy];
    require(printRate < rateBefore, "SCOPE: the print lowers the rate, the half this rule answers for");

    uint256 filledIn;
    uint256 ftOut;
    filledIn, ftOut = _OtcSlice.tryForward(e, ccy, usdIn);

    ghostOgCvlRate256[gate][ccy] = printRate;

    uint256 filledBack;
    uint256 usdcOut;
    filledBack, usdcOut = _OtcSlice.tryReverse(e, ccy, ftOut);

    mathint move = printRate > rateBefore ? printRate - rateBefore : rateBefore - printRate;
    assert(move * 10000 <= rateBefore * 2500 && filledBack == ftOut => usdcOut <= filledIn,
        "a round trip across one print pays out at most the USDC it took");
}

// MV-HL-251c: a full OTC round trip across a non-falling print within 25% never gains USDC.
// UNSAFE: a print within 25%, all the FT sold back; we lose larger prints and part sales
rule hlMvAnOtcRoundTripAcrossANonFallingPrintPaysOutNoMoreThanItTook(env e, bytes32 ccy, uint256 usdIn,
    uint256 printRate)
{
    address gate = _OtcSlice.rateSourceOf(ccy);
    mathint rateBefore = ghostOgCvlRate256[gate][ccy];
    require(printRate >= rateBefore, "SCOPE: the print keeps or raises the rate, the half this rule answers for");

    uint256 filledIn;
    uint256 ftOut;
    filledIn, ftOut = _OtcSlice.tryForward(e, ccy, usdIn);

    ghostOgCvlRate256[gate][ccy] = printRate;

    uint256 filledBack;
    uint256 usdcOut;
    filledBack, usdcOut = _OtcSlice.tryReverse(e, ccy, ftOut);

    mathint move = printRate > rateBefore ? printRate - rateBefore : rateBefore - printRate;
    assert(move * 10000 <= rateBefore * 2500 && filledBack == ftOut => usdcOut <= filledIn,
        "a round trip across one print pays out at most the USDC it took");
}

// --- reachability ---

// MV-RC-218b: a round trip across a falling print can sell back all the FT it bought.
rule rcMvAnOtcRoundTripAcrossAFallingPrintCanSellBackAllItsFt(env e, bytes32 ccy, uint256 usdIn, uint256 printRate) {
    address gate = _OtcSlice.rateSourceOf(ccy);
    mathint rateBefore = ghostOgCvlRate256[gate][ccy];
    require(printRate < rateBefore, "SCOPE: the print lowers the rate, the half this reach answers for");

    uint256 filledIn;
    uint256 ftOut;
    filledIn, ftOut = _OtcSlice.tryForward(e, ccy, usdIn);

    ghostOgCvlRate256[gate][ccy] = printRate;

    uint256 filledBack;
    uint256 usdcOut;
    filledBack, usdcOut = _OtcSlice.tryReverse(e, ccy, ftOut);

    mathint move = printRate > rateBefore ? printRate - rateBefore : rateBefore - printRate;
    satisfy(move > 0 && move * 10000 <= rateBefore * 2500 && ftOut > 0 && filledBack == ftOut,
        "a round trip across a print can sell all its FT back");
}

// MV-RC-218c: a round trip across a rising print can sell back all the FT it bought.
rule rcMvAnOtcRoundTripAcrossARisingPrintCanSellBackAllItsFt(env e, bytes32 ccy, uint256 usdIn, uint256 printRate) {
    address gate = _OtcSlice.rateSourceOf(ccy);
    mathint rateBefore = ghostOgCvlRate256[gate][ccy];
    require(printRate > rateBefore, "SCOPE: the print raises the rate, the half this reach answers for");

    uint256 filledIn;
    uint256 ftOut;
    filledIn, ftOut = _OtcSlice.tryForward(e, ccy, usdIn);

    ghostOgCvlRate256[gate][ccy] = printRate;

    uint256 filledBack;
    uint256 usdcOut;
    filledBack, usdcOut = _OtcSlice.tryReverse(e, ccy, ftOut);

    mathint move = printRate > rateBefore ? printRate - rateBefore : rateBefore - printRate;
    satisfy(move > 0 && move * 10000 <= rateBefore * 2500 && ftOut > 0 && filledBack == ftOut,
        "a round trip across a print can sell all its FT back");
}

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
