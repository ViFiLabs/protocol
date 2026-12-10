// Whether an owner's pending row stays payable through the signed payout. Own file: by topic only.

import "ssAMMHook_valid_state.spec";
import "../setup/ssAMMHook_solo.spec";

// The scene's neighbour models, bound at every setup.
override function setupssAMMHookModels() {
    setupssAMMHookNeighbours();
}

// The call the rule ranges over, as written; an entry file may hand a function only the arguments v4 admits.
function callSsPendingWidthFunction(env e, method f, calldataarg args) {
    f(e, args);
}

// SS-VT-14: no external function leaves a pending row worth more than a signed 128-bit payout of either reserve.
rule vtSsAPendingRowStaysWithinTheSignedPayoutWidth(env e, method f, calldataarg args, address owner)
filtered { f -> !EXCLUDED_FUNCTION_SS(f) } {
    setupssAMMHookValidState(e);

    mathint supplyBefore = SS_SHARE_SUPPLY();
    mathint pendingBefore = ghostSsPendingShares256[owner];
    require(supplyBefore == 0 || (ghostSsReserveZero128 * pendingBefore / supplyBefore <= 2^127 - 1
        && ghostSsReserveOne128 * pendingBefore / supplyBefore <= 2^127 - 1),
        "SCOPE: the owner's pending row is payable before the call");

    callSsPendingWidthFunction(e, f, args);

    mathint supply = SS_SHARE_SUPPLY();
    mathint pending = ghostSsPendingShares256[owner];
    assert(supply == 0 || (ghostSsReserveZero128 * pending / supply <= 2^127 - 1
        && ghostSsReserveOne128 * pending / supply <= 2^127 - 1),
        "an owner's pending row is always payable through the signed payout");
}
