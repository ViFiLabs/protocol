// What the core's writeDown and an ssAMM hook's claimEscrow receive from the keeper, and what the hook answers.

import "VifiKeeper_solo.spec";

// SCOPE: the keeper's own writeDown shares the selector and is compiled here, so its entry answers only the core's
methods {
    // UNSAFE: drops the core's refusals of a write down and what it books: only the call and its arguments are kept
    function _.writeDown(address venue, uint256 w, bytes32 evidence) external
        => vkRecordWriteDownCVL(venue, w, evidence) expect void UNRESOLVED;

    // UNSAFE: drops the hook's refusals (NotKeeper, NothingEscrowed, EscrowRefused) and its payment: no token moves
    function _.claimEscrow(address owner) external
        => vkRecordClaimEscrowCVL(calledContract) expect (uint256, uint256) UNRESOLVED;
}

// The arguments of the last write down the core received.
persistent ghost address ghostVkWriteDownVenue;

persistent ghost uint256 ghostVkWriteDownWorth;

persistent ghost bytes32 ghostVkWriteDownEvidence;

// The ssAMM hook each currency's pool key names, and the two tokens of a hook's one pool, in the pool's order.
persistent ghost mapping(bytes32 => address) ghostVkSsammHook;

persistent ghost mapping(address => address) ghostVkHookCurrency0;

persistent ghost mapping(address => address) ghostVkHookCurrency1;

// How often each hook was asked to pay a held leg, all hooks together, and what the last claim paid of each token.
persistent ghost mapping(address => mathint) ghostVkHookClaims;

persistent ghost mathint ghostVkAllClaims;

persistent ghost mapping(address => uint256) ghostVkClaimPaid;

function vkRecordWriteDownCVL(address venue, uint256 w, bytes32 evidence) {
    ghostVkWriteDownVenue = venue;
    ghostVkWriteDownWorth = w;
    ghostVkWriteDownEvidence = evidence;
}

// The hook's claimEscrow (ssAMMHook.claimEscrow): any two paid legs, answered in the order of the hook's own pool.
function vkRecordClaimEscrowCVL(address ssammHook) returns (uint256, uint256) {
    uint256 paid0;
    uint256 paid1;
    ghostVkHookClaims[ssammHook] = ghostVkHookClaims[ssammHook] + 1;
    ghostVkAllClaims = ghostVkAllClaims + 1;
    ghostVkClaimPaid[ghostVkHookCurrency0[ssammHook]] = paid0;
    ghostVkClaimPaid[ghostVkHookCurrency1[ssammHook]] = paid1;
    return (paid0, paid1);
}

// The core's answer to currency(id): the legs, and the ssAMM pool key's hook and tokens, each the same at every read.
function vkCurrencyWithItsSsammKeyCVL(bytes32 id) returns DataTypes.Currency {
    DataTypes.Currency c;
    require(c.ft == ghostMvCvlCurrencyFt[id] && c.rwaFiat == ghostMvCvlCurrencyRwaFiat[id],
        "SAFE: binds the legs of the answer to the currency's stored row");
    require(c.ssammKey.hooks == ghostVkSsammHook[id] && c.ssammKey.currency0 == ghostVkHookCurrency0[c.ssammKey.hooks]
        && c.ssammKey.currency1 == ghostVkHookCurrency1[c.ssammKey.hooks],
        "TRUSTED: a registered currency's pool key is the one its hook is bound to (AirlockLib._checkHookKey)");
    return c;
}

// The pool of a currency a rule names pairs its FT with its rwaFiat, in either order.
function vkRequireSsammPairsTheLegs(bytes32 id) {
    address ssammHook = ghostVkSsammHook[id];
    address ft = ghostMvCvlCurrencyFt[id];
    address rwaFiat = ghostMvCvlCurrencyRwaFiat[id];
    require(ft != rwaFiat, "TRUSTED: the ssAMM pairs two tokens (PoolManager.initialize)");
    require((ghostVkHookCurrency0[ssammHook] == ft && ghostVkHookCurrency1[ssammHook] == rwaFiat)
        || (ghostVkHookCurrency0[ssammHook] == rwaFiat && ghostVkHookCurrency1[ssammHook] == ft),
        "TRUSTED: a registered currency's ssAMM pool holds its FT and its rwaFiat (AirlockLib._checkHookKey)");
}
