// The expansion example with its figures filled in and the code it never runs cut. Own file: those cuts.

import "MetaVifi_LinkedssAMMHook_valid_state_expansion_example.spec";
import "setup/MetaVifi_LinkedssAMMHook_example_light_cuts.spec";
import "setup/MetaVifi_LinkedssAMMHook_example_light_definitions.spec";

// The example's start line for line, then the figures it leaves free.
override function setupMsExpansionExample(env e, address issuer, bytes32 id, int256 amount, address recipient,
    bytes data)
{
    setupMsExampleStart(e, issuer);
    require(id == ghostMvCurrencyIdOne && amount == 0 - MS_PURCHASE_USDC() && recipient == e.msg.sender,
        "SCOPE: the caller spends 1,000 USDC exact in, paid to itself");
    require(data.length == 0, "UNSAFE: no callback data");
    require(ghostERC20Balances128[_MetaVifi.usdc()][e.msg.sender] == MS_PURCHASE_USDC(),
        "SCOPE: the caller holds the 1,000 USDC it spends");
    msLightAddresses(e, issuer);
    msLightHolders(e, issuer, MS_PURCHASE_USDC());
}

// PROVER: the same integer as the shared mulDivRoundingCVL, from a table of the purchase's exact quotients
override function mulDivRoundingCVL(mathint numerator, mathint multiplier, mathint denominator, bool roundingUp)
    returns uint256
{
    ghostMathHits = ghostMathHits + 1;
    return msLightQuotient(numerator, multiplier, denominator, roundingUp);
}

// PROVER: the depth the start already sets, as a figure
override function readDSsAMMMathCVL(uint256 x, uint256 y, uint256 a) returns uint256 {
    ghostSsAMMMathHits = ghostSsAMMMathHits + 1;
    return msLightStablePoolDepth(x, y, a);
}

// TRUSTED: v4 buys the 998 redemption tokens for the fiat tokens its curve gives, and ends at its own price
override function swapPoolManagerCVL(address pm, address caller, PoolIdLibrary.PoolKey key, Hooks.SwapParams params)
    returns BalanceDeltaLibrary.BalanceDelta
{
    return msLightSwap(pm, caller, key, params, true, 0 - 998 * 10^18, 0 - 998 * 10^18, 65019314482920898858787,
        633204417628503410943914629139, 41571);
}

// SCOPE: the caller pays the 1,000 USDC it owes and gives nothing else
override function payVARQCallbackCVL(address payer, address core, bytes32 id, address token, uint256 owed) {
    msLightPayment(payer, core, id, token, owed, _MetaVifi.usdc(), MS_PURCHASE_USDC());
}

// --- reachability ---

// NOTE: The rule as written, from the same start; the mint, its swap's payment and the clock's check run the code.
// NOTE: Three helpers of the OTC desk, _quote, _unpack and _pack, are replaced on a reading of the code, not run.
use rule rcMsACallerSpends1000UsdcAfterTheRegistration;
