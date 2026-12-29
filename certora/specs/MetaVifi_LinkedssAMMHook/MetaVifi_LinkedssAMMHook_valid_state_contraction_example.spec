// One real start at which a contraction completes. Own file: it replaces mulDiv's answer for its one point.

import "MetaVifi_LinkedssAMMHook_valid_state.spec";
import "setup/MetaVifi_LinkedssAMMHook_contraction_example_definitions.spec";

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

// --- reachability ---

// MS-RC-30: after NGN's registration, a caller can sell one fiat token bought in the stable pool.
// NOTE: The allowance, share and breach invariants of the scene all hold at this start.
rule rcMsACallerSellsOneFiatTokenAfterTheRegistration(env e, address issuer, bytes32 id, int256 amount,
    address recipient, bytes data)
{
    setupMetaVifiLinkedssAMMHookValidState(e);
    requireInvariant belowFloorImpliesOpenBreachWithTheRealHook(e);
    setupMetaVifiLinkedssAMMHookInSwap();
    setupMsContractionExample(e, issuer, id, amount, recipient, data);
    require(e.block.number == 54043926, "SCOPE: one block number of the deployment's chain, at the call's time");
    DataTypes.Currency c = _MetaVifi.currency(ghostMvCurrencyIdOne);
    require(c.sLossU == 0 && c.bLossU == 0, "SCOPE: no loss was ever cut from the claims or the rent");
    require(to_mathint(_MetaVifi) > 65535 && to_mathint(_DbAirlockLib) > 65535 && to_mathint(_DbAycLib) > 65535
        && to_mathint(_DbGuarantorLib) > 65535 && to_mathint(_DbMintLib) > 65535
        && to_mathint(_DbOtcLib) > 65535 && to_mathint(_DbTerminationLib) > 65535
        && to_mathint(_DbVARQLib) > 65535 && to_mathint(_DbWaterfallLib) > 65535,
        "SCOPE: neither the core nor a library of it sits at a precompile's address");

    uint256 fiatSold;
    uint256 usdcPaid;
    fiatSold, usdcPaid = _MetaVifi.contraction(e, id, amount, recipient, data);
    msExampleAnswers();

    satisfy(to_mathint(fiatSold) == MS_SALE_FIAT() && to_mathint(usdcPaid) == MS_SALE_USDC()
        && ghostMvOneCurrencyZF256 == MS_PARKED_FIAT_AFTER(),
        "the sale returns, with the figures the code computes");
}
