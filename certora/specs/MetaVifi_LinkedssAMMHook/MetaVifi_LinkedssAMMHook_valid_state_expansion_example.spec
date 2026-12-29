// One real start at which an expansion completes. Own file: it replaces mulDiv's answer for its one point.

import "MetaVifi_LinkedssAMMHook_valid_state.spec";
import "setup/MetaVifi_LinkedssAMMHook_expansion_example_definitions.spec";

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

// MS-RC-31: after NGN's registration and one stable-pool purchase, 1,000 USDC can buy fiat tokens.
// NOTE: The allowance, share and breach invariants of the scene all hold at this start.
rule rcMsACallerSpends1000UsdcAfterTheRegistration(env e, address issuer, bytes32 id, int256 amount,
    address recipient, bytes data)
{
    setupMetaVifiLinkedssAMMHookValidState(e);
    requireInvariant belowFloorImpliesOpenBreachWithTheRealHook(e);
    setupMetaVifiLinkedssAMMHookInSwap();
    setupMsExpansionExample(e, issuer, id, amount, recipient, data);

    uint256 usdcSpent;
    uint256 fiatBought;
    usdcSpent, fiatBought = _MetaVifi.expansion(e, id, amount, recipient, data);
    msExampleAnswersThePurchase();

    satisfy(to_mathint(usdcSpent) == MS_PURCHASE_USDC() && to_mathint(fiatBought) == MS_PURCHASE_FIAT(),
        "the purchase returns, with the figures the code computes");
}
