// The fixed gate row's reads its twins state their claims with, each as the fixed gate computes it.

// A waiting print whose delay has passed: the gate already serves it, and its next door makes it live.
function ogMaturedCVL(env e) returns bool {
    return ghostOgPendingRate128 != 0 && to_mathint(e.block.timestamp) >= ghostOgPendingDeadline64;
}

// The served rate, as _live reads it: a matured waiting print, else the stored live rate.
function ogLiveRateCVL(env e) returns mathint {
    return ogMaturedCVL(e) ? ghostOgPendingRate128 : ghostOgAcceptedRate128;
}

// When the served rate went live, as _live reads it: a matured waiting print's deadline, else the stored clock.
function ogLiveAtCVL(env e) returns mathint {
    return ogMaturedCVL(e) ? ghostOgPendingDeadline64 : ghostOgAcceptedAt64;
}

// The gate's ordering floor, as _lastAcceptedPublishedAt reads it: the later of the signed time a rebind dropped and
// the waiting print's signed time, or the live one's when none waits.
function ogFloorCVL() returns mathint {
    mathint kept = ghostOgPendingRate128 != 0 ? ghostOgPendingPublishedAt64 : ghostOgAcceptedPublishedAt64;
    mathint dropped = ghostOgDroppedPublishedAt64[ghostOgCurrencyId];
    return kept > dropped ? kept : dropped;
}

// The charge a door gives back after its activation: a print still waiting, charged to the live window.
function ogChargeBackCVL(env e) returns mathint {
    return (ghostOgPendingRate128 != 0 && !ogMaturedCVL(e) && to_mathint(e.block.timestamp) < ghostOgWindowEnd64
        && ghostOgPendingChargeWindowEnd64 == ghostOgWindowEnd64) ? ghostOgPendingChargeBps32 : 0;
}

// A print the call set to wait: one waits now, and its rate or its signed time is not the one before.
function ogSetToWaitCVL(mathint pendingRateBefore, mathint pendingPublishedBefore) returns bool {
    return ghostOgPendingRate128 != 0
        && (ghostOgPendingRate128 != pendingRateBefore || ghostOgPendingPublishedAt64 != pendingPublishedBefore);
}

// One of the three doors that activate a matured waiting print first: poke, a rebind and a reset.
definition OG_ACTIVATING_DOOR(method f) returns bool =
    f.selector == sig:poke(bytes32).selector
    || f.selector == sig:bindProofRequest(bytes32, DataTypes.RateProofRequestParams).selector
    || f.selector == sig:resetAnchor(bytes32, uint256, uint256).selector;
