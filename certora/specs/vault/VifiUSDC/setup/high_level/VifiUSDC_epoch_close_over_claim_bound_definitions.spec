// What the epoch close's light rule takes from the claim bound, and its free quotient. Only that rule imports it.

// The vault's quotients, free, but one answer for one set of numbers, as the exact one.
persistent ghost ghostVuFreeQuotient(mathint, mathint, mathint, bool) returns uint256;

// Before the call: no more of the epoch claimed than requested, and no more reserved for it than it owes.
function requireVuEpochStart(env e, uint64 ep) {
    SETUP_VU(e, e);
    requireInvariant epochClaimTotalAtMostTheBatch(e);
    requireInvariant epochFundingAtMostItsObligation(e);
    require(ghostVuEpochPayouts[ep] >= 0, "SAFE: a count of writes, which starts at zero and only rises");
}

// After the call: the claim bound at this one epoch, as the invariant states it for all.
function requireVuClaimBoundAfterTheCall(uint64 ep) {
    mathint slack = VU_EPOCH_ROUNDING_SLACK(ep);
    mathint payouts = ghostVuEpochPayouts[ep];
    require(slack >= 0 && (slack < payouts * VU_EPOCH_SLACK_PER_PAYOUT(ep) || payouts == 0 && slack == 0),
        "PROVED: claimedSharesAtTheRateExceedTheDeliveredByLessThanOneUnitPerPayout");
}
