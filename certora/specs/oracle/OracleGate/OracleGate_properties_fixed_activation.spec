// How poke, rebinds and matured waiting prints move the live print, within the band, and when a rate is stale. Own file: by topic only.

import "OracleGate_valid_state_band_within_budget.spec";
import "OracleGate_valid_state_pending_order.spec";
import "setup/OracleGate_fixed_row_definitions.spec";
import "setup/OracleGate_fixed_row_twins_definitions.spec";

// The pins on this scene's models; an override binds only in the spec a conf verifies.
override function setupOracleGateModels() {
    setupOracleGateNeighbours();
}

// --- variable_transitions ---

// OG-VT-02a: the live rate changes only when poke, rebind or reset activates a matured print.
rule vtOgLiveRateMovesOnlyToAMaturedWaitingPrint(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_OG(f) } {
    env eFunc;
    requireSameEnv(e, eFunc);
    setupOracleGateFixedValidState(e);

    mathint rateBefore = ghostOgAcceptedRate128;
    mathint pendingRateBefore = ghostOgPendingRate128;
    bool maturedBefore = ogMaturedCVL(e);

    f(eFunc, args);

    mathint rateAfter = ghostOgAcceptedRate128;

    assert(rateAfter != rateBefore => maturedBefore && rateAfter == pendingRateBefore && OG_ACTIVATING_DOOR(f),
        "the live rate moves only to a matured waiting print, through poke, a rebind or a reset");
}

// OG-VT-04a: the live clock moves only to poke's block time or to a matured print's deadline.
rule vtOgLiveClockMovesOnlyByARefreshOrAnActivation(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_OG(f) } {
    env eFunc;
    requireSameEnv(e, eFunc);
    setupOracleGateFixedValidState(e);

    mathint acceptedAtBefore = ghostOgAcceptedAt64;
    mathint deadlineBefore = ghostOgPendingDeadline64;
    bool maturedBefore = ogMaturedCVL(e);

    f(eFunc, args);

    mathint acceptedAtAfter = ghostOgAcceptedAt64;

    assert(acceptedAtAfter != acceptedAtBefore
        => (f.selector == sig:poke(bytes32).selector && acceptedAtAfter == to_mathint(eFunc.block.timestamp))
        || (maturedBefore && acceptedAtAfter == deadlineBefore && OG_ACTIVATING_DOOR(f)),
        "the live clock moves only by poke's refresh or by an activation, to the block time or the deadline");
}

// OG-VT-06a: the live signed time changes only to that of poke's print or a matured one.
rule vtOgLivePublicationMovesOnlyToTheJudgedOrTheActivatedPrint(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_OG(f) } {
    env eFunc;
    requireSameEnv(e, eFunc);
    setupOracleGateFixedValidState(e);

    mathint publishedBefore = ghostOgAcceptedPublishedAt64;
    mathint pendingPublishedBefore = ghostOgPendingPublishedAt64;
    mathint printPublishedAt = ogPrintPublishedAt();
    bool maturedBefore = ogMaturedCVL(e);

    f(eFunc, args);

    mathint publishedAfter = ghostOgAcceptedPublishedAt64;

    assert(publishedAfter != publishedBefore
        => (f.selector == sig:poke(bytes32).selector && publishedAfter == printPublishedAt)
        || (maturedBefore && publishedAfter == pendingPublishedBefore && OG_ACTIVATING_DOOR(f)),
        "the live publication moves only to poke's print or to an activated waiting print's");
}

// --- state_transitions ---

// OG-ST-03a: a new live print's clock starts at the current block or at its matured deadline.
rule stOgALivePrintIsStampedWithTheBlockTimeOrItsDeadline(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_OG(f) } {
    setupOracleGateFixedValidState(e);

    mathint publishedBefore = ghostOgAcceptedPublishedAt64;
    mathint deadlineBefore = ghostOgPendingDeadline64;
    bool maturedBefore = ogMaturedCVL(e);

    f(e, args);

    mathint publishedAfter = ghostOgAcceptedPublishedAt64;
    mathint acceptedAtAfter = ghostOgAcceptedAt64;

    assert(publishedAfter != publishedBefore
        => acceptedAtAfter == to_mathint(e.block.timestamp) || (maturedBefore && acceptedAtAfter == deadlineBefore),
        "a new live print is stamped with the block time, or with its deadline when it activates");
}

// OG-ST-04a: each print going live carries the judged or the matured waiting print's rate.
rule stOgALivePrintTakesTheJudgedOrTheWaitingRate(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_OG(f) } {
    setupOracleGateFixedValidState(e);

    mathint publishedBefore = ghostOgAcceptedPublishedAt64;
    mathint pendingRateBefore = ghostOgPendingRate128;
    mathint printRate = ogPrintRate();
    bool maturedBefore = ogMaturedCVL(e);

    f(e, args);

    mathint publishedAfter = ghostOgAcceptedPublishedAt64;
    mathint rateAfter = ghostOgAcceptedRate128;

    assert(publishedAfter != publishedBefore => rateAfter == printRate
        || (maturedBefore && rateAfter == pendingRateBefore),
        "a new live print takes the judged print's rate, or the waiting print's on activation");
}

// OG-ST-05a: a signed time going live comes from the judged print or the matured waiting one.
rule stOgALivePrintRecordsTheJudgedOrTheWaitingTime(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_OG(f) } {
    setupOracleGateFixedValidState(e);

    mathint publishedBefore = ghostOgAcceptedPublishedAt64;
    mathint pendingPublishedBefore = ghostOgPendingPublishedAt64;
    mathint printPublishedAt = ogPrintPublishedAt();
    bool maturedBefore = ogMaturedCVL(e);

    f(e, args);

    mathint publishedAfter = ghostOgAcceptedPublishedAt64;

    assert(publishedAfter != publishedBefore => publishedAfter == printPublishedAt
        || (maturedBefore && publishedAfter == pendingPublishedBefore),
        "a new live print records the judged print's signed time, or the waiting print's on activation");
}

// --- high_level ---

// OG-HL-03a: the oracle accepts only price updates within the band around the rate it serves.
rule hlOgAnAcceptedPrintStaysInsideTheBandOfTheLiveRate(env e) {
    setupOracleGateFixedValidState(e);

    mathint liveBefore = ogLiveRateCVL(e);
    mathint bandBefore = ghostOgGuardBandBps64;
    mathint printRate = ogPrintRate();
    mathint deviation = printRate > liveBefore ? printRate - liveBefore : liveBefore - printRate;

    bool accepted; uint256 newRate; DataTypes.RejectReason reason;
    accepted, newRate, reason = _OracleGate.poke(e, ghostOgCurrencyId);

    assert(accepted => deviation <= (liveBefore * bandBefore) / BPS_OG_CVL(),
        "poke accepts only a print inside the band around the live rate");
}

// OG-HL-05a: poke reports an acceptance exactly when the gate's ordering floor moves.
rule hlOgPokeReportsAcceptanceExactlyWhenTheFloorMoves(env e) {
    setupOracleGateFixedValidState(e);

    mathint floorBefore = ogFloorCVL();

    bool accepted; uint256 newRate; DataTypes.RejectReason reason;
    accepted, newRate, reason = _OracleGate.poke(e, ghostOgCurrencyId);

    mathint floorAfter = ogFloorCVL();

    assert(accepted <=> floorAfter != floorBefore, "poke reports an acceptance exactly when the floor moves");
}

// OG-HL-05b: an acceptance raises the gate's ordering floor to the print's signed time.
rule hlOgAnAcceptanceRaisesTheFloorToThePrintsSignedTime(env e) {
    setupOracleGateFixedValidState(e);

    mathint printPublishedAt = ogPrintPublishedAt();

    bool accepted; uint256 newRate; DataTypes.RejectReason reason;
    accepted, newRate, reason = _OracleGate.poke(e, ghostOgCurrencyId);

    mathint floorAfter = ogFloorCVL();

    assert(accepted => floorAfter == printPublishedAt, "an acceptance raises the floor to the print's signed time");
}

// OG-HL-06a: a rejected price update changes nothing but the activation of a matured waiting print.
rule hlOgARejectedPrintChangesNothingButAnActivation(env e) {
    setupOracleGateFixedValidState(e);

    mathint bandBefore = ghostOgGuardBandBps64;
    mathint budgetBefore = ghostOgGuardMoveBudgetBps64;
    mathint tauOBefore = ghostOgGuardTauO64;
    mathint tauMBefore = ghostOgGuardTauM64;
    mathint tauStaleBefore = ghostOgGuardTauStale64;
    mathint rateBefore = ghostOgAcceptedRate128;
    mathint acceptedAtBefore = ghostOgAcceptedAt64;
    mathint publishedBefore = ghostOgAcceptedPublishedAt64;
    mathint windowEndBefore = ghostOgWindowEnd64;
    mathint spentBefore = ghostOgMoveAccumBps64;
    mathint pendingRateBefore = ghostOgPendingRate128;
    mathint deadlineBefore = ghostOgPendingDeadline64;
    mathint pendingPublishedBefore = ghostOgPendingPublishedAt64;
    mathint droppedBefore = ghostOgDroppedPublishedAt64[ghostOgCurrencyId];
    bool maturedBefore = ogMaturedCVL(e);

    bool accepted; uint256 newRate; DataTypes.RejectReason reason;
    accepted, newRate, reason = _OracleGate.poke(e, ghostOgCurrencyId);

    assert(!accepted => ghostOgGuardBandBps64 == bandBefore && ghostOgGuardMoveBudgetBps64 == budgetBefore
        && ghostOgGuardTauO64 == tauOBefore && ghostOgGuardTauM64 == tauMBefore
        && ghostOgGuardTauStale64 == tauStaleBefore && ghostOgWindowEnd64 == windowEndBefore
        && ghostOgMoveAccumBps64 == spentBefore && ghostOgDroppedPublishedAt64[ghostOgCurrencyId] == droppedBefore,
        "a rejected print keeps the guard, the window, the budget and the dropped signed time");
    assert(!accepted => ghostOgAcceptedRate128 == (maturedBefore ? pendingRateBefore : rateBefore)
        && ghostOgAcceptedAt64 == (maturedBefore ? deadlineBefore : acceptedAtBefore)
        && ghostOgAcceptedPublishedAt64 == (maturedBefore ? pendingPublishedBefore : publishedBefore)
        && ghostOgPendingRate128 == (maturedBefore ? 0 : pendingRateBefore),
        "a rejected print moves the live row only by activating a matured waiting print");
}

// OG-HL-10a: resending an accepted price update changes nothing except to activate a matured waiting print.
rule hlOgAnAcceptedPrintSentAgainChangesNothingButAnActivation(env e1, env e2) {
    setupOracleGateFixedValidState(e1);

    bool accepted; uint256 newRate; DataTypes.RejectReason reason;
    accepted, newRate, reason = _OracleGate.poke(e1, ghostOgCurrencyId);

    setupOracleGateFixedValidState(e2);

    mathint bandBefore = ghostOgGuardBandBps64;
    mathint budgetBefore = ghostOgGuardMoveBudgetBps64;
    mathint tauOBefore = ghostOgGuardTauO64;
    mathint tauMBefore = ghostOgGuardTauM64;
    mathint tauStaleBefore = ghostOgGuardTauStale64;
    mathint rateBefore = ghostOgAcceptedRate128;
    mathint acceptedAtBefore = ghostOgAcceptedAt64;
    mathint publishedBefore = ghostOgAcceptedPublishedAt64;
    mathint windowEndBefore = ghostOgWindowEnd64;
    mathint spentBefore = ghostOgMoveAccumBps64;
    mathint pendingRateBefore = ghostOgPendingRate128;
    mathint deadlineBefore = ghostOgPendingDeadline64;
    mathint pendingPublishedBefore = ghostOgPendingPublishedAt64;
    mathint droppedBefore = ghostOgDroppedPublishedAt64[ghostOgCurrencyId];
    bool maturedBefore = ogMaturedCVL(e2);

    bool acceptedAgain; uint256 newRateAgain; DataTypes.RejectReason reasonAgain;
    acceptedAgain, newRateAgain, reasonAgain = _OracleGate.poke(e2, ghostOgCurrencyId);

    assert(accepted => ghostOgGuardBandBps64 == bandBefore && ghostOgGuardMoveBudgetBps64 == budgetBefore
        && ghostOgGuardTauO64 == tauOBefore && ghostOgGuardTauM64 == tauMBefore
        && ghostOgGuardTauStale64 == tauStaleBefore && ghostOgWindowEnd64 == windowEndBefore
        && ghostOgMoveAccumBps64 == spentBefore && ghostOgDroppedPublishedAt64[ghostOgCurrencyId] == droppedBefore,
        "an accepted print sent again spends nothing and keeps the guard, window and dropped signed time");
    assert(accepted => ghostOgAcceptedRate128 == (maturedBefore ? pendingRateBefore : rateBefore)
        && ghostOgAcceptedAt64 == (maturedBefore ? deadlineBefore : acceptedAtBefore)
        && ghostOgAcceptedPublishedAt64 == (maturedBefore ? pendingPublishedBefore : publishedBefore)
        && ghostOgPendingRate128 == (maturedBefore ? 0 : pendingRateBefore),
        "an accepted print sent again moves the live row only by activating a matured waiting print");
}

// OG-HL-23a: a rebind keeps the guard and the move window.
rule hlOgARebindKeepsTheGuardAndTheWindow(env e, bytes32 id, DataTypes.RateProofRequestParams request) {
    setupOracleGateFixedValidState(e);
    require(id == ghostOgCurrencyId, "SCOPE: the rebind of the followed currency, whose row the ghosts mirror");

    mathint bandBefore = ghostOgGuardBandBps64;
    mathint budgetBefore = ghostOgGuardMoveBudgetBps64;
    mathint tauOBefore = ghostOgGuardTauO64;
    mathint tauMBefore = ghostOgGuardTauM64;
    mathint tauStaleBefore = ghostOgGuardTauStale64;
    mathint windowEndBefore = ghostOgWindowEnd64;

    _OracleGate.bindProofRequest(e, id, request);

    assert(ghostOgGuardBandBps64 == bandBefore && ghostOgGuardMoveBudgetBps64 == budgetBefore
        && ghostOgGuardTauO64 == tauOBefore && ghostOgGuardTauM64 == tauMBefore
        && ghostOgGuardTauStale64 == tauStaleBefore && ghostOgWindowEnd64 == windowEndBefore,
        "a rebind keeps the guard and the window");
}

// OG-HL-23b: a rebind moves the live row only by activating a matured waiting print.
rule hlOgARebindMovesTheLiveRowOnlyByActivatingAMaturedPrint(env e, bytes32 id,
    DataTypes.RateProofRequestParams request)
{
    setupOracleGateFixedValidState(e);
    require(id == ghostOgCurrencyId, "SCOPE: the rebind of the followed currency, whose row the ghosts mirror");

    mathint rateBefore = ghostOgAcceptedRate128;
    mathint acceptedAtBefore = ghostOgAcceptedAt64;
    mathint publishedBefore = ghostOgAcceptedPublishedAt64;
    mathint pendingRateBefore = ghostOgPendingRate128;
    mathint deadlineBefore = ghostOgPendingDeadline64;
    mathint pendingPublishedBefore = ghostOgPendingPublishedAt64;
    bool maturedBefore = ogMaturedCVL(e);

    _OracleGate.bindProofRequest(e, id, request);

    assert(ghostOgAcceptedRate128 == (maturedBefore ? pendingRateBefore : rateBefore)
        && ghostOgAcceptedAt64 == (maturedBefore ? deadlineBefore : acceptedAtBefore)
        && ghostOgAcceptedPublishedAt64 == (maturedBefore ? pendingPublishedBefore : publishedBefore),
        "a rebind moves the live row only by activating a matured waiting print");
}

// OG-HL-23c: a rebind leaves no print waiting and gives a dropped one's charge back.
rule hlOgARebindLeavesNoPrintWaitingAndGivesItsChargeBack(env e, bytes32 id,
    DataTypes.RateProofRequestParams request)
{
    setupOracleGateFixedValidState(e);
    require(id == ghostOgCurrencyId, "SCOPE: the rebind of the followed currency, whose row the ghosts mirror");

    mathint spentBefore = ghostOgMoveAccumBps64;
    mathint chargeBack = ogChargeBackCVL(e);

    _OracleGate.bindProofRequest(e, id, request);

    assert(ghostOgPendingRate128 == 0 && ghostOgMoveAccumBps64 == spentBefore - chargeBack,
        "a rebind leaves no print waiting and gives a dropped one's charge back");
}

// OG-HL-24a: a currency reads stale once its served rate has been live past the staleness age.
rule hlOgIsStaleFollowsTheLiveAge(env e) {
    setupOracleGateFixedValidState(e);

    mathint liveAtBefore = ogLiveAtCVL(e);
    mathint tauStaleBefore = ghostOgGuardTauStale64;

    bool stale = _OracleGate.isStale(e, ghostOgCurrencyId);

    assert(stale <=> to_mathint(e.block.timestamp) - liveAtBefore > tauStaleBefore,
        "a rate is stale exactly when its live age outlived the staleness age");
}

// OG-VT-19: no call lowers the gate's ordering floor, so a later rebind keeps the time of a dropped print.
rule vtOgTheOrderFloorNeverFalls(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_OG(f) } {
    setupOracleGateFixedValidState(e);
    requireInvariant pendingPrintSignedAfterTheDroppedOne(e);

    mathint floorBefore = ogFloorCVL();

    f(e, args);

    assert(ogFloorCVL() >= floorBefore, "no call lowers the order floor");
}
