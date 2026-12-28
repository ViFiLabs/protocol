// The price of a trade the desk fills whole, one point per door. Own file: those points and their cuts.

import "../setup/otc/MetaVifi_desk_whole_fill_point_definitions.spec";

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

// --- high_level ---

// MV-HL-67a: at one point, a whole reverse fill pays no more USDC than an expansion charges.
// UNSAFE: supplies scaled to 1,000 RT; we lose the books a registration leaves
// NOTE: The expansion's price is taken before its own fee, which only raises what it charges.
rule hlMvAWholeReverseFillPaysAtMostWhatAnExpansionChargesAtOnePoint(env e, bytes32 id, int256 amount,
    address recipient, bytes data)
{
    setupMvReverseWholeFillPoint(e, id, amount, recipient, data);
    mathint parkedBefore = ghostMvOneCurrencyZF256;

    uint256 ftIn;
    uint256 usdcOut;
    ftIn, usdcOut = _MetaVifi.contraction(e, id, amount, recipient, data);

    assert(ghostMvOneCurrencyZF256 == parkedBefore + ftIn
        => usdcOut * MV_WHOLE_FILL_EXPANSION_PRICE() <= ftIn * 1000000,
        "a reverse fill pays at most the USDC an expansion charges for its FT");
}

// MV-HL-69a: at one point, a whole forward fill gives no more FT than the exit mark.
// UNSAFE: supplies scaled to 1,000 RT; we lose the books a registration leaves
rule hlMvAWholeForwardFillGivesNoMoreFtThanTheExitMarkAtOnePoint(env e, bytes32 id, int256 amount,
    address recipient, bytes data)
{
    setupMvForwardWholeFillPoint(e, id, amount, recipient, data);
    mathint parkedBefore = ghostMvOneCurrencyZF256;

    uint256 usdcIn;
    uint256 ftOut;
    usdcIn, ftOut = _MetaVifi.expansion(e, id, amount, recipient, data);

    assert(ghostMvOneCurrencyZF256 == parkedBefore - ftOut
        => ftOut * 1000000 <= usdcIn * MV_WHOLE_FILL_LIVE_PRICE(),
        "a forward fill gives no more FT per dollar than the exit takes back for one dollar");
}

// --- reachability ---

// MV-RC-64a: at one point, the desk can take all the FT and the hub pays.
rule rcMvTheDeskCanTakeAWholeContractionAtOnePoint(env e, bytes32 id, int256 amount, address recipient, bytes data) {
    setupMvReverseWholeFillPoint(e, id, amount, recipient, data);

    uint256 ftIn;
    uint256 usdcOut;
    ftIn, usdcOut = _MetaVifi.contraction(e, id, amount, recipient, data);

    satisfy(usdcOut == 715180 && ghostMvOneCurrencyHU256 == 9283386 && ghostMvOneCurrencyQU256 == 1434
        && ghostMvOneCurrencyZF256 == 2000000000000000000000,
        "the desk parks the 1000 FT, the hub pays the gross and the vault books the fee");
}

// MV-RC-66a: at one point, the desk can take all the USDC and sell parked FT.
rule rcMvTheDeskCanTakeAWholeExpansionAtOnePoint(env e, bytes32 id, int256 amount, address recipient, bytes data) {
    setupMvForwardWholeFillPoint(e, id, amount, recipient, data);

    uint256 usdcIn;
    uint256 ftOut;
    usdcIn, ftOut = _MetaVifi.expansion(e, id, amount, recipient, data);

    satisfy(usdcIn == 300000 && ghostMvOneCurrencyHU256 == 299400 && ghostMvOneCurrencyQU256 == 600
        && to_mathint(ftOut) == 417797729999999999999,
        "the desk sells parked FT for the whole input, the hub books the net and the vault the fee");
}
