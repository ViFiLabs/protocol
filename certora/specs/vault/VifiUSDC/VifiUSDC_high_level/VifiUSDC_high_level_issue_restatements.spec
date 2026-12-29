// The rounding a closed epoch leaves behind. Own file: new rules only.

import "../VifiUSDC_state/VifiUSDC_valid_state.spec";
import "../setup/core/VifiUSDC_solo.spec";

// The scene's neighbour models, bound at every setup.
override function setupVifiUSDCModels() {
    setupVifiUSDCNeighbours();
}

// The keeper's mark moves the core's marks, which the core model redraws.
override function onMarkVifiKeeperCVL(env e) {
    mvMarkYieldEffectCVL();
}

// An epoch's claimed shares at its rate less what it delivered, both in USDC times the shares requested.
definition VU_EPOCH_ROUNDING_SLACK(uint64 ep) returns mathint =
    ghostVuEpochClaimedShares256[ep] * ghostVuEpochObligation256[ep]
    - ghostVuEpochDelivered256[ep] * ghostVuEpochSharesRequested256[ep];

// What one payout can leave behind, in the same units: one raw USDC unit or one raw share's USDC, the larger.
definition VU_EPOCH_SLACK_PER_PAYOUT(uint64 ep) returns mathint =
    ghostVuEpochSharesRequested256[ep] > ghostVuEpochObligation256[ep]
        ? ghostVuEpochSharesRequested256[ep] : ghostVuEpochObligation256[ep];

// --- valid_state ---

// VU-VS-66: an epoch's claimed shares at its rate exceed its booked payouts by rounding only.
// NOTE: A redeem floors its shares' USDC (_settlementAssets), a withdraw rounds its shares up and a dust
// discharge books shares worth less than a raw unit with nothing delivered (_dischargeDust); each payout is one write
// of the claimed shares (ghostVuEpochPayouts).
// NOTE: Proved in two parts: hlVuEveryCallKeepsTheEpochRoundingUnderOneUnitPerPayout and its lemmas cover every call,
// this invariant's own run covers the constructor.
invariant claimedSharesAtTheRateExceedTheDeliveredByLessThanOneUnitPerPayout(env e, uint64 ep)
    VU_EPOCH_ROUNDING_SLACK(ep) >= 0
        && (VU_EPOCH_ROUNDING_SLACK(ep) < ghostVuEpochPayouts[ep] * VU_EPOCH_SLACK_PER_PAYOUT(ep)
            || ghostVuEpochPayouts[ep] == 0 && VU_EPOCH_ROUNDING_SLACK(ep) == 0)
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } { preserved with (env eFunc) { SETUP_FULL_VU(e, eFunc); } }

// --- high_level ---

// VU-HL-55a: when an epoch closes, its funding exceeds its booked payouts by rounding only.
// NOTE: Each claim and each dust discharge rounds toward the epoch, so a closed epoch returns its rounding to the core
// (VifiUSDC._closeEpoch), less than a unit per payout.
// NOTE: The first check is the closing call's own rounding; the second adds the rounding of the calls before it.
rule hlVuAClosedEpochLeavesLessThanOneUnitPerPayoutUndelivered(env e, method f, calldataarg args, uint64 ep)
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } {
    setupVifiUSDCValidState(e);
    requireInvariant claimedSharesAtTheRateExceedTheDeliveredByLessThanOneUnitPerPayout(e, ep);

    bool openBefore = ghostVuEpochClaimedShares256[ep] != ghostVuEpochSharesRequested256[ep];
    mathint claimedBefore = ghostVuEpochClaimedShares256[ep];
    mathint deliveredBefore = ghostVuEpochDelivered256[ep];
    mathint payoutsBefore = ghostVuEpochPayouts[ep];

    f(e, args);

    bool closes = openBefore && ghostVuEpochClaimedShares256[ep] == ghostVuEpochSharesRequested256[ep];
    assert(closes => (ghostVuEpochClaimedShares256[ep] - claimedBefore) * ghostVuEpochObligation256[ep]
            - (ghostVuEpochDelivered256[ep] - deliveredBefore) * ghostVuEpochSharesRequested256[ep]
            < (ghostVuEpochPayouts[ep] - payoutsBefore) * VU_EPOCH_SLACK_PER_PAYOUT(ep),
        "the closing call itself rounds away less than one unit per payout it makes");
    assert(closes => (ghostVuEpochPaid256[ep] - ghostVuEpochDelivered256[ep]) * ghostVuEpochSharesRequested256[ep]
            < ghostVuEpochPayouts[ep] * VU_EPOCH_SLACK_PER_PAYOUT(ep),
        "a closed epoch leaves undelivered less than one raw unit, or one raw share's USDC, per payout");
}
