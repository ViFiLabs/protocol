// An epoch's rounding per payout over every call, its roundings proved apart. Own file: its own mulDiv model.

import "../VifiUSDC_state/VifiUSDC_valid_state.spec";
import "../setup/core/VifiUSDC_solo.spec";
import "../setup/high_level/VifiUSDC_epoch_payout_rounding_facts_definitions.spec";

// The scene's neighbour models, bound at every setup.
override function setupVifiUSDCModels() {
    setupVifiUSDCNeighbours();
}

// The keeper's mark moves the core's marks, which the core model redraws.
override function onMarkVifiKeeperCVL(env e) {
    mvMarkYieldEffectCVL();
}

// PROVER: any answer, the same for the same operands and rounding, so it covers the exact quotient and divides nothing
override function mulDivRoundingCVL(mathint numerator, mathint multiplier, mathint denominator, bool roundingUp)
    returns uint256
{
    ghostMathHits = ghostMathHits + 1;
    if (denominator == 0) {
        revert("mulDiv divides by zero");
    }
    return ghostVuMulDivQuotient(numerator, multiplier, denominator, roundingUp);
}

// --- high_level ---

// VU-HL-107: outside an upgrade, every call keeps an epoch's rounding under one unit per payout.
// NOTE: The invariant on an epoch's claimed shares and delivered USDC, one call at a time and from the same bound. The
// constructor's case, where every figure is zero, is the invariant's own run.
rule hlVuEveryCallKeepsTheEpochRoundingUnderOneUnitPerPayout(env e, method f, calldataarg args, uint64 ep)
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } {
    SETUP_VU(e, e);
    requireInvariant unpricedEpochOwesNothing(e);
    requireInvariant unpricedEpochDeliveredNothing(e);
    requireInvariant unpricedEpochHasNoClaims(e);
    requireInvariant pricedEpochIsBeforeTheOpenEpoch(e);

    mathint c0 = ghostVuEpochClaimedShares256[ep];
    mathint d0 = ghostVuEpochDelivered256[ep];
    mathint p0 = ghostVuEpochPayouts[ep];
    mathint batch = ghostVuEpochSharesRequested256[ep];
    mathint owed = ghostVuEpochObligation256[ep];
    require(VU_PR_BOUND(c0, d0, p0, batch, owed), "SAFE: the start of an induction step, the bound the call must keep");

    f(e, args);

    mathint c1 = ghostVuEpochClaimedShares256[ep];
    mathint d1 = ghostVuEpochDelivered256[ep];
    mathint p1 = ghostVuEpochPayouts[ep];
    require(vuPrAFlooredPayoutKeepsTheBound(c0, d0, p0, c1, d1, p1, batch, owed),
        "PROVED: hlVuAFlooredPayoutKeepsTheEpochRoundingBound");
    require(vuPrARoundedUpPayoutKeepsTheBound(c0, d0, p0, c1, d1, p1, batch, owed),
        "PROVED: hlVuARoundedUpPayoutKeepsTheEpochRoundingBound");

    assert(VU_PR_BOUND(c1, d1, p1, ghostVuEpochSharesRequested256[ep], ghostVuEpochObligation256[ep]),
        "the claimed shares' worth exceeds what was delivered by less than one unit per payout");
}
