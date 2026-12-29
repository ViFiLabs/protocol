// The contraction example with its figures filled in and the code it never runs cut. Own file: those cuts.

import "MetaVifi_LinkedssAMMHook_valid_state_contraction_example.spec";
import "setup/MetaVifi_LinkedssAMMHook_example_light_cuts.spec";
import "setup/MetaVifi_LinkedssAMMHook_example_light_definitions.spec";

// ==================== Definitions ====================

// The example's start line for line, then the figures it leaves free.
override function setupMsContractionExample(env e, address issuer, bytes32 id, int256 amount, address recipient,
    bytes data)
{
    setupMsExampleStart(e, issuer);
    require(id == ghostMvCurrencyIdOne && amount == 0 - MS_SALE_FIAT() && recipient == e.msg.sender,
        "SCOPE: the caller sells one fiat token exact in, paid to itself");
    require(data.length == 0, "UNSAFE: no callback data");
    msLightAddresses(e, issuer);
    msLightHolders(e, issuer, 0);
}

// The same integer as the shared mulDivRoundingCVL, from a table of the sale's exact quotients
override function mulDivRoundingCVL(mathint numerator, mathint multiplier, mathint denominator, bool roundingUp)
    returns uint256
{
    ghostMathHits = ghostMathHits + 1;
    return msLightQuotient(numerator, multiplier, denominator, roundingUp);
}

// The depth the start already sets, as a figure.
override function readDSsAMMMathCVL(uint256 x, uint256 y, uint256 a) returns uint256 {
    ghostSsAMMMathHits = ghostSsAMMMathHits + 1;
    return msLightStablePoolDepth(x, y, a);
}

// TRUSTED: v4 sells the 0.000716 redemption tokens for the fiat tokens its curve asks, and ends at its own price
override function swapPoolManagerCVL(address pm, address caller, PoolIdLibrary.PoolKey key, Hooks.SwapParams params)
    returns BalanceDeltaLibrary.BalanceDelta
{
    return msLightSwap(pm, caller, key, params, false, 716 * 10^12, 716 * 10^12, 0 - 47578200681319834,
        645843187052842777622979485802, 41966);
}

// SCOPE: the caller pays the one fiat token it owes and gives nothing else
override function payVARQCallbackCVL(address payer, address core, bytes32 id, address token, uint256 owed) {
    msLightPayment(payer, core, id, token, owed, ghostMvOneCurrencyFt, MS_SALE_FIAT());
}

// ==================== Properties ====================

// NOTE: The rule as written, from the same start; the buy-back's payment, the burn and the clock's check run the code.
// NOTE: Three helpers of the OTC desk, _quote, _unpack and _pack, are replaced on a reading of the code, not run.
use rule rcMsACallerSellsOneFiatTokenAfterTheRegistration;
