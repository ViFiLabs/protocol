// The vault's epoch close over the bound of what claims leave behind. Own file: it takes that bound after the call.

import "VifiUSDC_high_level_issue_restatements.spec";
import "../setup/high_level/VifiUSDC_epoch_close_over_claim_bound_definitions.spec";

// The scene's neighbour models, bound at every setup.
override function setupVifiUSDCModels() {
    setupVifiUSDCNeighbours();
}

// The keeper's mark moves the core's marks, which the core model redraws.
override function onMarkVifiKeeperCVL(env e) {
    mvMarkYieldEffectCVL();
}

// PROVER: every quotient free and never refusing; the claim bound after the call carries the rounding
override function mulDivRoundingCVL(mathint numerator, mathint multiplier, mathint denominator, bool roundingUp)
    returns uint256
{
    return ghostVuFreeQuotient(numerator, multiplier, denominator, roundingUp);
}

// --- high_level ---

// VU-HL-55b: a closing epoch leaves less than a unit per payout of its funding undelivered.
// NOTE: The claim bound is taken for the epoch after the call. What is left to prove: a closing call is a payout, and
// the epoch is never funded past what it owes.
rule hlVuAClosingEpochKeepsBackLessThanOneUnitPerPayout(env e, method f, calldataarg args, uint64 ep)
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } {
    requireVuEpochStart(e, ep);
    bool openBefore = ghostVuEpochClaimedShares256[ep] != ghostVuEpochSharesRequested256[ep];

    f(e, args);

    requireVuClaimBoundAfterTheCall(ep);
    bool closes = openBefore && ghostVuEpochClaimedShares256[ep] == ghostVuEpochSharesRequested256[ep];
    assert(closes => (ghostVuEpochPaid256[ep] - ghostVuEpochDelivered256[ep]) * ghostVuEpochSharesRequested256[ep]
            < ghostVuEpochPayouts[ep] * VU_EPOCH_SLACK_PER_PAYOUT(ep),
        "what the close returns to the core is rounding: under one raw unit, or one raw share's USDC, for each claim");
}

// --- reachability ---

// VU-RC-95: a redemption can close an epoch and leave part of its funding undelivered.
// NOTE: On the premises of the rule above, the quotients free here too: it shows they leave a closing call to read,
// not what the shipped arithmetic returns.
rule rcVuARedemptionCanCloseAnEpochUnderTheClaimBound(env e, uint256 shares, address receiver, address controller,
    uint64 ep)
{
    requireVuEpochStart(e, ep);
    bool openBefore = ghostVuEpochClaimedShares256[ep] != ghostVuEpochSharesRequested256[ep];

    redeem(e, shares, receiver, controller);

    requireVuClaimBoundAfterTheCall(ep);
    bool closes = openBefore && ghostVuEpochClaimedShares256[ep] == ghostVuEpochSharesRequested256[ep];
    satisfy(closes && ghostVuEpochPaid256[ep] > ghostVuEpochDelivered256[ep],
        "the last claim is in, and the core gets a remainder back");
}
