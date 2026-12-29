// One Guarantor asks to withdraw every share of a pool they nearly own. Own file: its first rule is expected to fail.

import "../setup/ssAMMHook_pending_width_point_definitions.spec";

// The scene's neighbour models, bound at every setup.
override function setupssAMMHookModels() {
    setupssAMMHookNeighbours();
}

// --- variable_transitions ---

// SS-VT-14a: a full withdrawal request leaves pending shares worth at most a signed 128-bit payout.
// UNSAFE: one pool after two deposits, its shares computed outside the prover; we lose other starts
rule vtSsAFullWithdrawalRequestStaysWithinTheSignedPayoutWidth(env e, address owner, address issuer) {
    setupSsPendingWidthPoint(e, owner, issuer);

    _ssAMMHook.requestRemoveLiquidity(e, owner, require_uint256(SS_POINT_OWNER_SHARES()));

    mathint supply = SS_SHARE_SUPPLY();
    mathint pending = ghostSsPendingShares256[owner];
    assert(ghostSsReserveZero128 * pending / supply <= SS_POINT_MAX_PAYOUT()
        && ghostSsReserveOne128 * pending / supply <= SS_POINT_MAX_PAYOUT(),
        "each leg of the pending shares' slice fits the signed payout");
}

// --- reachability ---

// SS-RC-73: a Guarantor who owns nearly the whole pool can ask to withdraw every share.
// UNSAFE: one pool after two deposits, its shares computed outside the prover; we lose other starts
rule rcSsAGuarantorCanAskToWithdrawNearlyTheWholePool(env e, address owner, address issuer) {
    setupSsPendingWidthPoint(e, owner, issuer);

    uint256 unlocksAt = _ssAMMHook.requestRemoveLiquidity(e, owner, require_uint256(SS_POINT_OWNER_SHARES()));

    satisfy(ghostSsPendingShares256[owner] == SS_POINT_OWNER_SHARES() && ghostSsShares256[owner] == 0
        && to_mathint(unlocksAt) == e.block.timestamp + 604800 && ghostSsUnlockAt256[owner] == to_mathint(unlocksAt),
        "every share is pending and withdrawable seven days later");
}
