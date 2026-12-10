// The gate's rates, clocks, windows, bands, budgets, registration and proof requests, and who may change them. Own file: by topic only.

import "OracleGate_valid_state.spec";
import "setup/OracleGate_solo.spec";
import "setup/OracleGate_properties_definitions.spec";

// The pins on this scene's models; an override binds only in the spec a conf verifies.
override function setupOracleGateModels() {
    setupOracleGateNeighbours();
}

// --- variable_transitions ---

// OG-VT-01: a registered currency's accepted rate never falls back to zero.
rule vtOgAcceptedRateStaysPositive(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_OG(f) } {
    env eFunc;
    SETUP_OG(e, eFunc);

    f(eFunc, args);

    mathint rateAfter = ghostOgAcceptedRate128;

    assert(rateAfter != 0, "a registered currency keeps a positive accepted rate");
}

// OG-VT-03: every call leaves a currency's last acceptance time at or after its old value.
rule vtOgAcceptanceTimeNeverDecreases(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_OG(f) } {
    env eFunc;
    SETUP_OG(e, eFunc);
    requireInvariant acceptanceNotAfterNow(e);

    mathint acceptedAtBefore = ghostOgAcceptedAt64;

    f(eFunc, args);

    mathint acceptedAtAfter = ghostOgAcceptedAt64;

    assert(acceptedAtAfter >= acceptedAtBefore, "the last acceptance time never moves back");
}

// OG-VT-05: the signed time behind a currency's accepted rate never moves back.
rule vtOgAcceptedPublicationNeverDecreases(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_OG(f) } {
    env eFunc;
    SETUP_OG(e, eFunc);

    mathint publishedBefore = ghostOgAcceptedPublishedAt64;

    f(eFunc, args);

    mathint publishedAfter = ghostOgAcceptedPublishedAt64;

    assert(publishedAfter >= publishedBefore, "the accepted rate never regresses to an older publication");
}

// OG-VT-07: the end of a currency's move window never moves back.
rule vtOgWindowEndNeverDecreases(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_OG(f) } {
    env eFunc;
    SETUP_OG(e, eFunc);

    mathint windowEndBefore = ghostOgWindowEnd64;

    f(eFunc, args);

    mathint windowEndAfter = ghostOgWindowEnd64;

    assert(windowEndAfter >= windowEndBefore, "the move window end never moves back");
}

// OG-VT-08: a currency's move window is advanced only once it has expired.
rule vtOgWindowEndMovesOnlyOnceExpired(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_OG(f) } {
    env eFunc;
    SETUP_OG(e, eFunc);

    mathint windowEndBefore = ghostOgWindowEnd64;

    f(eFunc, args);

    mathint windowEndAfter = ghostOgWindowEnd64;

    assert(windowEndAfter != windowEndBefore => e.block.timestamp >= windowEndBefore,
        "a live move window is never advanced");
}

// OG-VT-09: when a call moves a currency's move window, the new window ends past the current block.
rule vtOgAdvancedWindowEndsAfterNow(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_OG(f) } {
    env eFunc;
    SETUP_OG(e, eFunc);

    mathint windowEndBefore = ghostOgWindowEnd64;

    f(eFunc, args);

    mathint windowEndAfter = ghostOgWindowEnd64;

    assert(windowEndAfter != windowEndBefore => windowEndAfter > e.block.timestamp,
        "an advanced move window contains the current block");
}

// OG-VT-11: a registered currency's band changes only by setting it or the guard.
rule vtOgBandMovesOnlyThroughItsSetters(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_OG(f) } {
    env eFunc;
    SETUP_OG(e, eFunc);

    mathint bandBefore = ghostOgGuardBandBps64;

    f(eFunc, args);

    mathint bandAfter = ghostOgGuardBandBps64;

    assert(bandAfter != bandBefore
        => (f.selector == sig:setGuard(bytes32, DataTypes.OracleGuardParams).selector
            || f.selector == sig:setBandBps(bytes32, uint64).selector),
        "the band moves only through setGuard or setBandBps");
}

// OG-VT-12: a registered currency's move budget changes only by setting it or the guard.
rule vtOgMoveBudgetMovesOnlyThroughItsSetters(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_OG(f) } {
    env eFunc;
    SETUP_OG(e, eFunc);

    mathint budgetBefore = ghostOgGuardMoveBudgetBps64;

    f(eFunc, args);

    mathint budgetAfter = ghostOgGuardMoveBudgetBps64;

    assert(budgetAfter != budgetBefore
        => (f.selector == sig:setGuard(bytes32, DataTypes.OracleGuardParams).selector
            || f.selector == sig:setMoveBudgetBps(bytes32, uint64).selector),
        "the move budget moves only through setGuard or setMoveBudgetBps");
}

// OG-VT-13: a registered currency's allowed age changes only by setting it or the guard.
rule vtOgObservationAgeMovesOnlyThroughItsSetters(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_OG(f) } {
    env eFunc;
    SETUP_OG(e, eFunc);

    mathint tauOBefore = ghostOgGuardTauO64;

    f(eFunc, args);

    mathint tauOAfter = ghostOgGuardTauO64;

    assert(tauOAfter != tauOBefore
        => (f.selector == sig:setGuard(bytes32, DataTypes.OracleGuardParams).selector
            || f.selector == sig:setTauO(bytes32, uint64).selector),
        "the maximum print age moves only through setGuard or setTauO");
}

// OG-VT-14: a registered currency's window length changes only by setting it or the guard.
rule vtOgMoveWindowMovesOnlyThroughItsSetters(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_OG(f) } {
    env eFunc;
    SETUP_OG(e, eFunc);

    mathint tauMBefore = ghostOgGuardTauM64;

    f(eFunc, args);

    mathint tauMAfter = ghostOgGuardTauM64;

    assert(tauMAfter != tauMBefore
        => (f.selector == sig:setGuard(bytes32, DataTypes.OracleGuardParams).selector
            || f.selector == sig:setTauM(bytes32, uint64).selector),
        "the move window length moves only through setGuard or setTauM");
}

// OG-VT-15: a registered currency's staleness age changes only by setting it or the guard.
rule vtOgStalenessAgeMovesOnlyThroughItsSetters(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_OG(f) } {
    env eFunc;
    SETUP_OG(e, eFunc);

    mathint tauStaleBefore = ghostOgGuardTauStale64;

    f(eFunc, args);

    mathint tauStaleAfter = ghostOgGuardTauStale64;

    assert(tauStaleAfter != tauStaleBefore
        => (f.selector == sig:setGuard(bytes32, DataTypes.OracleGuardParams).selector
            || f.selector == sig:setTauStale(bytes32, uint64).selector),
        "the staleness age moves only through setGuard or setTauStale");
}

// OG-VT-16: only registration marks a currency as registered.
rule vtOgACurrencyIsRegisteredOnlyByRegisterCurrency(env e, method f, calldataarg args, bytes32 anyId)
filtered { f -> !EXCLUDED_FUNCTION_OG(f) } {
    env eFunc;
    SETUP_OG(e, eFunc);

    DataTypes.OracleGateState rowBefore = _OracleGate.currencyState(e, anyId);
    mathint rateBefore = rowBefore.acceptedRate;

    f(eFunc, args);

    DataTypes.OracleGateState rowAfter = _OracleGate.currencyState(e, anyId);
    mathint rateAfter = rowAfter.acceptedRate;

    assert(rateBefore == 0 && rateAfter != 0
        => f.selector == sig:registerCurrency(bytes32, uint256, DataTypes.OracleGuardParams).selector,
        "a currency is registered only through registerCurrency");
}

// OG-VT-17: a currency's proof request is set or replaced only by binding one.
rule vtOgAProofRequestIsBoundOnlyByBindProofRequest(env e, method f, calldataarg args, address anyZk, bytes32 anyId)
filtered { f -> !EXCLUDED_FUNCTION_OG(f) } {
    env eFunc;
    SETUP_OG(e, eFunc);

    mathint bindsBefore = ghostOzCvlRegisterCount[anyZk][anyId];

    f(eFunc, args);

    mathint bindsAfter = ghostOzCvlRegisterCount[anyZk][anyId];

    assert(bindsAfter != bindsBefore
        => f.selector == sig:bindProofRequest(bytes32, DataTypes.RateProofRequestParams).selector,
        "a proof request is bound only through bindProofRequest");
}

// OG-VT-18: one call to the gate binds or replaces at most one proof request, for one currency at one OracleZk.
rule vtOgACallBindsTheProofRequestOfOneCurrencyAtMost(env e, method f, calldataarg args, address zk1, bytes32 id1,
    address zk2, bytes32 id2)
filtered { f -> !EXCLUDED_FUNCTION_OG(f) } {
    env eFunc;
    SETUP_OG(e, eFunc);

    mathint firstBindsBefore = ghostOzCvlRegisterCount[zk1][id1];
    mathint secondBindsBefore = ghostOzCvlRegisterCount[zk2][id2];

    f(eFunc, args);

    mathint firstBindsAfter = ghostOzCvlRegisterCount[zk1][id1];
    mathint secondBindsAfter = ghostOzCvlRegisterCount[zk2][id2];

    assert((zk1 != zk2 || id1 != id2) && firstBindsAfter != firstBindsBefore => secondBindsAfter == secondBindsBefore,
        "a call binds one proof request at most");
}

// --- state_transitions ---

// OG-ST-01: a registered currency's move window moves only by whole multiples of the old window length.
rule stOgWindowAdvancesInWholeWindows(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_OG(f) } {
    setupOracleGateValidState(e);

    mathint windowEndBefore = ghostOgWindowEnd64;
    mathint tauMBefore = ghostOgGuardTauM64;

    f(e, args);

    mathint windowEndAfter = ghostOgWindowEnd64;

    assert(windowEndAfter != windowEndBefore => (windowEndAfter - windowEndBefore) % tauMBefore == 0,
        "the move window advances in whole windows of its length");
}

// OG-ST-02: a call moving a registered currency's move window ends it at most one old window length after now.
rule stOgAdvancedWindowEndsWithinOneWindowOfNow(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_OG(f) } {
    setupOracleGateValidState(e);

    mathint windowEndBefore = ghostOgWindowEnd64;
    mathint tauMBefore = ghostOgGuardTauM64;

    f(e, args);

    mathint windowEndAfter = ghostOgWindowEnd64;

    assert(windowEndAfter != windowEndBefore => windowEndAfter <= e.block.timestamp + tauMBefore,
        "an advanced window is the one that contains the current block");
}

// OG-ST-03: an accepted price update stamps the currency's acceptance with the block time.
rule stOgAcceptanceStampsTheBlockTime(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_OG(f) } {
    setupOracleGateValidState(e);

    mathint publishedBefore = ghostOgAcceptedPublishedAt64;

    f(e, args);

    mathint publishedAfter = ghostOgAcceptedPublishedAt64;
    mathint acceptedAtAfter = ghostOgAcceptedAt64;

    assert(publishedAfter != publishedBefore => acceptedAtAfter == e.block.timestamp,
        "an acceptance is stamped with the current block time");
}

// OG-ST-05: the signed time of an accepted price update is stored with the currency's rate.
rule stOgAcceptanceRecordsThePrintTime(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_OG(f) } {
    setupOracleGateValidState(e);

    mathint publishedBefore = ghostOgAcceptedPublishedAt64;
    mathint printPublishedAt = ogPrintPublishedAt();

    f(e, args);

    mathint publishedAfter = ghostOgAcceptedPublishedAt64;

    assert(publishedAfter != publishedBefore => publishedAfter == printPublishedAt,
        "an acceptance records the signed time of the print it judged");
}

// OG-ST-06: a registered currency's rate changes only when a new price update is accepted.
rule stOgRateMovesOnlyWithANewPrint(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_OG(f) } {
    setupOracleGateValidState(e);

    mathint rateBefore = ghostOgAcceptedRate128;
    mathint publishedBefore = ghostOgAcceptedPublishedAt64;

    f(e, args);

    mathint rateAfter = ghostOgAcceptedRate128;
    mathint publishedAfter = ghostOgAcceptedPublishedAt64;

    assert(rateAfter != rateBefore => publishedAfter != publishedBefore,
        "the accepted rate moves only with a newly accepted print");
}

// OG-ST-09: if a registered currency's move window advances with no acceptance, its spent moves start at zero.
rule stOgWindowAdvancedWithoutAnAcceptanceStartsUnspent(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_OG(f) } {
    setupOracleGateValidState(e);

    mathint windowEndBefore = ghostOgWindowEnd64;
    mathint publishedBefore = ghostOgAcceptedPublishedAt64;

    f(e, args);

    mathint windowEndAfter = ghostOgWindowEnd64;
    mathint publishedAfter = ghostOgAcceptedPublishedAt64;
    mathint spentAfter = ghostOgMoveAccumBps64;

    assert(windowEndAfter != windowEndBefore && publishedAfter == publishedBefore => spentAfter == 0,
        "a window advanced without an acceptance starts with nothing spent");
}

// OG-ST-10: while a registered currency's move window is live, only an acceptance changes its spent moves.
rule stOgLiveWindowKeepsItsSpentMovesWithoutAnAcceptance(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_OG(f) } {
    setupOracleGateValidState(e);

    mathint windowEndBefore = ghostOgWindowEnd64;
    mathint publishedBefore = ghostOgAcceptedPublishedAt64;
    mathint spentBefore = ghostOgMoveAccumBps64;

    f(e, args);

    mathint publishedAfter = ghostOgAcceptedPublishedAt64;
    mathint spentAfter = ghostOgMoveAccumBps64;

    assert(e.block.timestamp < windowEndBefore && publishedAfter == publishedBefore => spentAfter == spentBefore,
        "inside a live window the spent moves change only with an acceptance");
}

// OG-ST-11: a call moves the row of at most one currency of the gate.
rule stOgACallMovesOneCurrencyRowOnly(env e, method f, calldataarg args, bytes32 id2)
filtered { f -> !EXCLUDED_FUNCTION_OG(f) } {
    setupOracleGateValidState(e);
    require(id2 != ghostOgCurrencyId, "SCOPE: two distinct currencies");

    DataTypes.OracleGateState otherBefore = _OracleGate.currencyState(e, id2);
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

    f(e, args);

    DataTypes.OracleGateState otherAfter = _OracleGate.currencyState(e, id2);
    mathint bandAfter = ghostOgGuardBandBps64;
    mathint budgetAfter = ghostOgGuardMoveBudgetBps64;
    mathint tauOAfter = ghostOgGuardTauO64;
    mathint tauMAfter = ghostOgGuardTauM64;
    mathint tauStaleAfter = ghostOgGuardTauStale64;
    mathint rateAfter = ghostOgAcceptedRate128;
    mathint acceptedAtAfter = ghostOgAcceptedAt64;
    mathint publishedAfter = ghostOgAcceptedPublishedAt64;
    mathint windowEndAfter = ghostOgWindowEnd64;
    mathint spentAfter = ghostOgMoveAccumBps64;
    bool rowMoved = bandAfter != bandBefore || budgetAfter != budgetBefore || tauOAfter != tauOBefore
        || tauMAfter != tauMBefore || tauStaleAfter != tauStaleBefore || rateAfter != rateBefore
        || acceptedAtAfter != acceptedAtBefore || publishedAfter != publishedBefore
        || windowEndAfter != windowEndBefore || spentAfter != spentBefore;
    bool otherKept = otherAfter.guard.bandBps == otherBefore.guard.bandBps
        && otherAfter.guard.moveBudgetBps == otherBefore.guard.moveBudgetBps
        && otherAfter.guard.tauO == otherBefore.guard.tauO && otherAfter.guard.tauM == otherBefore.guard.tauM
        && otherAfter.guard.tauStale == otherBefore.guard.tauStale
        && otherAfter.acceptedRate == otherBefore.acceptedRate && otherAfter.acceptedAt == otherBefore.acceptedAt
        && otherAfter.acceptedPublishedAt == otherBefore.acceptedPublishedAt
        && otherAfter.windowEnd == otherBefore.windowEnd && otherAfter.moveAccumBps == otherBefore.moveAccumBps;

    assert(rowMoved => otherKept, "a call moves one currency's row only");
}

// --- high_level ---

// OG-HL-01: the oracle accepts only price updates signed after the last accepted one.
rule hlOgAcceptedPrintIsNewerThanTheLastAccepted(env e) {
    setupOracleGateValidState(e);

    mathint publishedBefore = ghostOgAcceptedPublishedAt64;
    mathint printPublishedAt = ogPrintPublishedAt();

    bool accepted; uint256 newRate; DataTypes.RejectReason reason;
    accepted, newRate, reason = _OracleGate.poke(e, ghostOgCurrencyId);

    assert(accepted => printPublishedAt > publishedBefore, "poke accepts only a newer print");
}

// OG-HL-02: the oracle rejects price updates older than the allowed age.
rule hlOgAcceptedPrintWasSignedWithinThePrintAge(env e) {
    setupOracleGateValidState(e);

    mathint tauOBefore = ghostOgGuardTauO64;
    mathint printPublishedAt = ogPrintPublishedAt();

    bool accepted; uint256 newRate; DataTypes.RejectReason reason;
    accepted, newRate, reason = _OracleGate.poke(e, ghostOgCurrencyId);

    assert(accepted => e.block.timestamp - printPublishedAt <= tauOBefore,
        "poke accepts only a print within its maximum age");
}

// OG-HL-05: the oracle says accepted exactly for the price updates it takes as new.
rule hlOgPokeReportsAcceptanceExactlyWhenItTakesANewPrint(env e) {
    setupOracleGateValidState(e);

    mathint publishedBefore = ghostOgAcceptedPublishedAt64;

    bool accepted; uint256 newRate; DataTypes.RejectReason reason;
    accepted, newRate, reason = _OracleGate.poke(e, ghostOgCurrencyId);

    mathint publishedAfter = ghostOgAcceptedPublishedAt64;

    assert(accepted <=> publishedAfter != publishedBefore, "poke reports an acceptance exactly when it takes a print");
}

// OG-HL-06: a rejected price update leaves the currency's guard, rate, clocks, window and spend unchanged.
rule hlOgRejectedPrintChangesNothing(env e) {
    setupOracleGateValidState(e);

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

    bool accepted; uint256 newRate; DataTypes.RejectReason reason;
    accepted, newRate, reason = _OracleGate.poke(e, ghostOgCurrencyId);

    mathint bandAfter = ghostOgGuardBandBps64;
    mathint budgetAfter = ghostOgGuardMoveBudgetBps64;
    mathint tauOAfter = ghostOgGuardTauO64;
    mathint tauMAfter = ghostOgGuardTauM64;
    mathint tauStaleAfter = ghostOgGuardTauStale64;
    mathint rateAfter = ghostOgAcceptedRate128;
    mathint acceptedAtAfter = ghostOgAcceptedAt64;
    mathint publishedAfter = ghostOgAcceptedPublishedAt64;
    mathint windowEndAfter = ghostOgWindowEnd64;
    mathint spentAfter = ghostOgMoveAccumBps64;

    assert(!accepted => (bandAfter == bandBefore && budgetAfter == budgetBefore && tauOAfter == tauOBefore
        && tauMAfter == tauMBefore && tauStaleAfter == tauStaleBefore && rateAfter == rateBefore
        && acceptedAtAfter == acceptedAtBefore && publishedAfter == publishedBefore
        && windowEndAfter == windowEndBefore && spentAfter == spentBefore),
        "a rejected print holds the last accepted state and the budget");
}

// OG-HL-07: the oracle reports a zero rate for a price update it rejects.
rule hlOgRejectedPrintReportsNoRate(env e) {
    setupOracleGateValidState(e);

    bool accepted; uint256 newRate; DataTypes.RejectReason reason;
    accepted, newRate, reason = _OracleGate.poke(e, ghostOgCurrencyId);

    assert(!accepted => newRate == 0, "a rejection reports no rate");
}

// OG-HL-08: the oracle reports an accepted price update's rate as the new rate.
rule hlOgAcceptedPrintReportsItsRate(env e) {
    setupOracleGateValidState(e);

    mathint printRate = ogPrintRate();

    bool accepted; uint256 newRate; DataTypes.RejectReason reason;
    accepted, newRate, reason = _OracleGate.poke(e, ghostOgCurrencyId);

    assert(accepted => newRate == printRate, "an acceptance reports the print's rate");
}

// OG-HL-09: the oracle gives no rejection reason exactly when it accepts the price update.
rule hlOgPokeReportsNoReasonExactlyWhenItAccepts(env e) {
    setupOracleGateValidState(e);

    bool accepted; uint256 newRate; DataTypes.RejectReason reason;
    accepted, newRate, reason = _OracleGate.poke(e, ghostOgCurrencyId);

    assert(accepted <=> reason == DataTypes.RejectReason.NONE, "poke names a reason exactly when it rejects");
}

// OG-HL-11: setting the guard leaves the currency with exactly those limits.
rule hlOgSetGuardStoresTheLimits(env e, DataTypes.OracleGuardParams limits) {
    setupOracleGateValidState(e);

    _OracleGate.setGuard(e, ghostOgCurrencyId, limits);

    mathint bandAfter = ghostOgGuardBandBps64;
    mathint budgetAfter = ghostOgGuardMoveBudgetBps64;
    mathint tauOAfter = ghostOgGuardTauO64;
    mathint tauMAfter = ghostOgGuardTauM64;
    mathint tauStaleAfter = ghostOgGuardTauStale64;

    assert(bandAfter == limits.bandBps && budgetAfter == limits.moveBudgetBps && tauOAfter == limits.tauO
        && tauMAfter == limits.tauM && tauStaleAfter == limits.tauStale,
        "setGuard installs exactly the limits it is given");
}

// OG-HL-12: setting the band leaves the currency with exactly that band.
rule hlOgSetBandBpsStoresTheBand(env e, uint64 value) {
    setupOracleGateValidState(e);

    _OracleGate.setBandBps(e, ghostOgCurrencyId, value);

    mathint bandAfter = ghostOgGuardBandBps64;

    assert(bandAfter == value, "setBandBps installs the band it is given");
}

// OG-HL-13: setting the move budget leaves the currency with exactly that budget.
rule hlOgSetMoveBudgetBpsStoresTheBudget(env e, uint64 value) {
    setupOracleGateValidState(e);

    _OracleGate.setMoveBudgetBps(e, ghostOgCurrencyId, value);

    mathint budgetAfter = ghostOgGuardMoveBudgetBps64;

    assert(budgetAfter == value, "setMoveBudgetBps installs the budget it is given");
}

// OG-HL-14: setting the allowed age leaves the currency with exactly that age.
rule hlOgSetTauOStoresTheObservationAge(env e, uint64 value) {
    setupOracleGateValidState(e);

    _OracleGate.setTauO(e, ghostOgCurrencyId, value);

    mathint tauOAfter = ghostOgGuardTauO64;

    assert(tauOAfter == value, "setTauO installs the maximum print age it is given");
}

// OG-HL-15: setting the window length leaves the currency with exactly that length.
rule hlOgSetTauMStoresTheMoveWindow(env e, uint64 value) {
    setupOracleGateValidState(e);

    _OracleGate.setTauM(e, ghostOgCurrencyId, value);

    mathint tauMAfter = ghostOgGuardTauM64;

    assert(tauMAfter == value, "setTauM installs the window length it is given");
}

// OG-HL-16: setting the staleness age leaves the currency with exactly that age.
rule hlOgSetTauStaleStoresTheStalenessAge(env e, uint64 value) {
    setupOracleGateValidState(e);

    _OracleGate.setTauStale(e, ghostOgCurrencyId, value);

    mathint tauStaleAfter = ghostOgGuardTauStale64;

    assert(tauStaleAfter == value, "setTauStale installs the staleness age it is given");
}

// OG-HL-17: registering a currency stores the genesis rate given as its accepted rate.
rule hlOgRegisterCurrencyStoresTheGenesisRate(env e, bytes32 id, uint256 genesisRate,
    DataTypes.OracleGuardParams limits)
{
    setupOracleGateValidState(e);

    _OracleGate.registerCurrency(e, id, genesisRate, limits);

    DataTypes.OracleGateState rowAfter = _OracleGate.currencyState(e, id);
    mathint rateAfter = rowAfter.acceptedRate;

    assert(rateAfter == genesisRate, "a registration starts from the genesis rate it is given");
}

// OG-HL-18: registering a currency stores the limits given as its guard.
rule hlOgRegisterCurrencyStoresTheLimits(env e, bytes32 id, uint256 genesisRate, DataTypes.OracleGuardParams limits) {
    setupOracleGateValidState(e);

    _OracleGate.registerCurrency(e, id, genesisRate, limits);

    DataTypes.OracleGateState rowAfter = _OracleGate.currencyState(e, id);
    mathint bandAfter = rowAfter.guard.bandBps;
    mathint budgetAfter = rowAfter.guard.moveBudgetBps;
    mathint tauOAfter = rowAfter.guard.tauO;
    mathint tauMAfter = rowAfter.guard.tauM;
    mathint tauStaleAfter = rowAfter.guard.tauStale;

    assert(bandAfter == limits.bandBps && budgetAfter == limits.moveBudgetBps && tauOAfter == limits.tauO
        && tauMAfter == limits.tauM && tauStaleAfter == limits.tauStale,
        "a registration installs exactly the limits it is given");
}

// OG-HL-19: registering a currency starts its acceptance clock at the current block.
rule hlOgRegisterCurrencyStartsTheAcceptanceClockNow(env e, bytes32 id, uint256 genesisRate,
    DataTypes.OracleGuardParams limits)
{
    setupOracleGateValidState(e);

    _OracleGate.registerCurrency(e, id, genesisRate, limits);

    DataTypes.OracleGateState rowAfter = _OracleGate.currencyState(e, id);
    mathint acceptedAtAfter = rowAfter.acceptedAt;

    assert(acceptedAtAfter == e.block.timestamp, "a registration starts the acceptance clock now");
}

// OG-HL-20: registering a currency opens its first move window from now for one window length.
rule hlOgRegisterCurrencyOpensOneWindowFromNow(env e, bytes32 id, uint256 genesisRate,
    DataTypes.OracleGuardParams limits)
{
    setupOracleGateValidState(e);

    _OracleGate.registerCurrency(e, id, genesisRate, limits);

    DataTypes.OracleGateState rowAfter = _OracleGate.currencyState(e, id);
    mathint windowEndAfter = rowAfter.windowEnd;

    assert(windowEndAfter == e.block.timestamp + limits.tauM, "a registration opens one window from now");
}

// OG-HL-21: registering a currency starts it with no moves spent in its first window.
rule hlOgRegisterCurrencyStartsWithNothingSpent(env e, bytes32 id, uint256 genesisRate,
    DataTypes.OracleGuardParams limits)
{
    setupOracleGateValidState(e);

    _OracleGate.registerCurrency(e, id, genesisRate, limits);

    DataTypes.OracleGateState rowAfter = _OracleGate.currencyState(e, id);
    mathint spentAfter = rowAfter.moveAccumBps;

    assert(spentAfter == 0, "a registration starts with the whole move budget");
}

// OG-HL-22: binding a proof request stores its verifier and parameters hash under its id.
rule hlOgBindProofRequestHandsTheRequestToItsOracleZk(env e, bytes32 id,
    DataTypes.RateProofRequestParams request)
{
    setupOracleGateValidState(e);

    address zk = _OracleGate.zk();

    _OracleGate.bindProofRequest(e, id, request);

    address verifierAfter = ghostOzCvlProofRequestVerifier[zk][id];
    bytes32 parametersHashAfter = ghostOzCvlProofRequestParametersHash[zk][id];

    assert(verifierAfter == request.verifier && parametersHashAfter == request.parametersHash,
        "the gate binds the request it is given at its own OracleZk");
}

// OG-HL-25: right after registration, an earlier update at the genesis rate within the allowed age is accepted.
rule hlOgAPrintSignedBeforeRegistrationIsAcceptedWithinTheAge(env e, bytes32 id, uint256 genesisRate,
    DataTypes.OracleGuardParams limits)
{
    setupOracleGateValidState(e);

    address zk = _OracleGate.zk();
    mathint printRate = ghostOzCvlPrintRate256[zk][id];
    mathint printPublishedAt = ghostOzCvlPrintPublishedAt64[zk][id];

    _OracleGate.registerCurrency(e, id, genesisRate, limits);

    bool accepted; uint256 newRate; DataTypes.RejectReason reason;
    accepted, newRate, reason = _OracleGate.poke(e, id);

    bool earlyPrintInAge = printPublishedAt != 0 && printPublishedAt < e.block.timestamp
        && e.block.timestamp - printPublishedAt <= limits.tauO && printRate == genesisRate;

    assert(earlyPrintInAge => accepted, "a print signed before the registration is accepted within its age");
}

// --- reachability ---

// OG-RC-01: anyone can have a rate-moving price update accepted for a registered currency.
rule rcOgPokeCanAcceptAPrintThatMovesTheRate(env e) {
    setupOracleGateValidState(e);

    mathint rateBefore = ghostOgAcceptedRate128;

    bool accepted; uint256 newRate; DataTypes.RejectReason reason;
    accepted, newRate, reason = _OracleGate.poke(e, ghostOgCurrencyId);

    mathint rateAfter = ghostOgAcceptedRate128;

    satisfy(accepted && rateAfter != rateBefore, "a poke can move the accepted rate");
}

// OG-RC-02: the oracle can turn a request down because no price update exists yet.
rule rcOgPokeCanRejectAMissingPrint(env e) {
    setupOracleGateValidState(e);

    bool accepted; uint256 newRate; DataTypes.RejectReason reason;
    accepted, newRate, reason = _OracleGate.poke(e, ghostOgCurrencyId);

    satisfy(reason == DataTypes.RejectReason.NO_PRINT, "a poke can find no print");
}

// OG-RC-03: the oracle can turn down a price update it has already accepted.
rule rcOgPokeCanRejectAnAlreadyAcceptedPrint(env e) {
    setupOracleGateValidState(e);

    bool accepted; uint256 newRate; DataTypes.RejectReason reason;
    accepted, newRate, reason = _OracleGate.poke(e, ghostOgCurrencyId);

    satisfy(reason == DataTypes.RejectReason.ALREADY_ACCEPTED, "a poke can meet an already accepted print");
}

// OG-RC-04: the oracle can turn down a price update older than the allowed age.
rule rcOgPokeCanRejectAStalePublication(env e) {
    setupOracleGateValidState(e);

    bool accepted; uint256 newRate; DataTypes.RejectReason reason;
    accepted, newRate, reason = _OracleGate.poke(e, ghostOgCurrencyId);

    satisfy(reason == DataTypes.RejectReason.STALE_PUBLICATION, "a poke can meet a print past its age");
}

// OG-RC-05: the oracle can turn down a price update outside the band.
rule rcOgPokeCanRejectAPrintOutsideTheBand(env e) {
    setupOracleGateValidState(e);

    bool accepted; uint256 newRate; DataTypes.RejectReason reason;
    accepted, newRate, reason = _OracleGate.poke(e, ghostOgCurrencyId);

    satisfy(reason == DataTypes.RejectReason.DEVIATION, "a poke can meet a print outside the band");
}

// OG-RC-06: the oracle can turn down a price update whose move would overspend the budget.
rule rcOgPokeCanRejectAPrintPastTheMoveBudget(env e) {
    setupOracleGateValidState(e);

    bool accepted; uint256 newRate; DataTypes.RejectReason reason;
    accepted, newRate, reason = _OracleGate.poke(e, ghostOgCurrencyId);

    satisfy(reason == DataTypes.RejectReason.MOVE_BUDGET, "a poke can meet a print past the move budget");
}

// OG-RC-08: even a caller the governance refuses can get a price update accepted.
rule rcOgACallerWithoutGovernanceCanPokeInAPrint(env e) {
    setupOracleGateValidState(e);

    bool allowed = ogGovernanceAllows(e.msg.sender, sig:poke(bytes32).selector);

    bool accepted; uint256 newRate; DataTypes.RejectReason reason;
    accepted, newRate, reason = _OracleGate.poke(e, ghostOgCurrencyId);

    satisfy(!allowed && accepted, "anyone can poke a print in");
}

// OG-RC-09: the governance can retune a currency whose move window has expired, which advances the window.
rule rcOgARetuneCanAdvanceAnExpiredWindow(env e, DataTypes.OracleGuardParams limits) {
    setupOracleGateValidState(e);

    mathint windowEndBefore = ghostOgWindowEnd64;

    _OracleGate.setGuard(e, ghostOgCurrencyId, limits);

    mathint windowEndAfter = ghostOgWindowEnd64;

    satisfy(e.block.timestamp >= windowEndBefore && windowEndAfter > windowEndBefore,
        "a retune can advance an expired window");
}

// OG-RC-10: anyone can get a price update accepted that renews an expired move window.
rule rcOgAnAcceptanceCanAdvanceAnExpiredWindow(env e) {
    setupOracleGateValidState(e);

    mathint windowEndBefore = ghostOgWindowEnd64;

    bool accepted; uint256 newRate; DataTypes.RejectReason reason;
    accepted, newRate, reason = _OracleGate.poke(e, ghostOgCurrencyId);

    mathint windowEndAfter = ghostOgWindowEnd64;

    satisfy(accepted && windowEndAfter > windowEndBefore, "an acceptance can open a new window");
}

// OG-RC-11: a registered currency's rate can be read as stale.
rule rcOgTheAcceptedRateCanGoStale(env e) {
    setupOracleGateValidState(e);

    bool stale = _OracleGate.isStale(e, ghostOgCurrencyId);

    satisfy(stale, "an accepted rate can outlive its staleness age");
}

// OG-RC-12: a price update refused for the budget can pass once its window has expired.
rule rcOgAPrintPastTheBudgetCanBeAcceptedInALaterWindow(env e1, env e2) {
    setupOracleGateValidState(e1);

    bool accepted; uint256 newRate; DataTypes.RejectReason reason;
    accepted, newRate, reason = _OracleGate.poke(e1, ghostOgCurrencyId);

    setupOracleGateValidState(e2);
    require(e2.block.timestamp >= e1.block.timestamp, "SCOPE: the second poke comes no earlier than the first");

    bool acceptedLater; uint256 newRateLater; DataTypes.RejectReason reasonLater;
    acceptedLater, newRateLater, reasonLater = _OracleGate.poke(e2, ghostOgCurrencyId);

    satisfy(reason == DataTypes.RejectReason.MOVE_BUDGET && acceptedLater,
        "a print past the budget can pass in a later window");
}

// --- reverts ---

// OG-RV-01: registering a currency fails for the zero id.
rule rvOgRegisterCurrencyRefusesTheZeroId(env e, bytes32 id, uint256 genesisRate,
    DataTypes.OracleGuardParams limits)
{
    setupOracleGateValidState(e);

    bool zeroId = id == to_bytes32(0);

    _OracleGate.registerCurrency@withrevert(e, id, genesisRate, limits);
    bool reverted = lastReverted;

    assert(zeroId => reverted, "registration refuses the zero currency id");
}

// OG-RV-02: registering an already registered currency fails.
rule rvOgRegisterCurrencyRefusesARegisteredCurrency(env e, bytes32 id, uint256 genesisRate,
    DataTypes.OracleGuardParams limits)
{
    setupOracleGateValidState(e);

    DataTypes.OracleGateState rowBefore = _OracleGate.currencyState(e, id);
    bool registered = rowBefore.acceptedRate != 0;

    _OracleGate.registerCurrency@withrevert(e, id, genesisRate, limits);
    bool reverted = lastReverted;

    assert(registered => reverted, "registration refuses a currency already registered");
}

// OG-RV-03: registration refuses a genesis rate at or below the rate floor or at or above the rate ceiling.
rule rvOgRegisterCurrencyRefusesABadGenesisRate(env e, bytes32 id, uint256 genesisRate,
    DataTypes.OracleGuardParams limits)
{
    setupOracleGateValidState(e);

    bool badRate = genesisRate <= _OracleGate.RATE_FLOOR() || genesisRate >= _OracleGate.RATE_CEILING();

    _OracleGate.registerCurrency@withrevert(e, id, genesisRate, limits);
    bool reverted = lastReverted;

    assert(badRate => reverted, "registration refuses a genesis rate outside the range");
}

// OG-RV-04: registration refuses limits out of range, or a staleness age at or below the allowed age.
rule rvOgRegisterCurrencyRefusesLimitsOutsideTheCaps(env e, bytes32 id, uint256 genesisRate,
    DataTypes.OracleGuardParams limits)
{
    setupOracleGateValidState(e);

    bool withinCaps = ogGuardWithinCaps(limits.bandBps, limits.moveBudgetBps, limits.tauO, limits.tauM,
        limits.tauStale);

    _OracleGate.registerCurrency@withrevert(e, id, genesisRate, limits);
    bool reverted = lastReverted;

    assert(!withinCaps => reverted, "registration refuses limits outside the caps");
}

// OG-RV-05: binding a proof request fails for a currency that is not registered.
rule rvOgBindProofRequestRefusesAnUnregisteredCurrency(env e, bytes32 id, DataTypes.RateProofRequestParams request) {
    setupOracleGateValidState(e);

    DataTypes.OracleGateState rowBefore = _OracleGate.currencyState(e, id);
    bool unregistered = rowBefore.acceptedRate == 0;

    _OracleGate.bindProofRequest@withrevert(e, id, request);
    bool reverted = lastReverted;

    assert(unregistered => reverted, "a proof request binds only to a registered currency");
}

// OG-RV-06: a price update for an unregistered currency fails.
rule rvOgPokeRefusesAnUnregisteredCurrency(env e, bytes32 id) {
    setupOracleGateValidState(e);

    DataTypes.OracleGateState rowBefore = _OracleGate.currencyState(e, id);
    bool unregistered = rowBefore.acceptedRate == 0;

    _OracleGate.poke@withrevert(e, id);
    bool reverted = lastReverted;

    assert(unregistered => reverted, "poke refuses a currency that is not registered");
}

// OG-RV-07: while OracleZk holds no future-dated update, a request for a registered currency never fails.
rule rvOgPokeOfTheCurrencyAlwaysAnswers(env e) {
    setupOracleGateValidState(e);

    _OracleGate.poke@withrevert(e, ghostOgCurrencyId);
    bool reverted = lastReverted;

    assert(!reverted, "a poke of a registered currency always answers");
}

// OG-RV-08: setting the guard of an unregistered currency fails.
rule rvOgSetGuardRefusesAnUnregisteredCurrency(env e, bytes32 id, DataTypes.OracleGuardParams limits) {
    setupOracleGateValidState(e);

    DataTypes.OracleGateState rowBefore = _OracleGate.currencyState(e, id);
    bool unregistered = rowBefore.acceptedRate == 0;

    _OracleGate.setGuard@withrevert(e, id, limits);
    bool reverted = lastReverted;

    assert(unregistered => reverted, "setGuard refuses a currency that is not registered");
}

// OG-RV-21: setting a registered currency's guard fails for a caller the governance refuses.
rule rvOgSetGuardRefusesACallerTheGovernanceDoesNotAllow(env e, DataTypes.OracleGuardParams limits) {
    setupOracleGateValidState(e);

    bool allowed = ogGovernanceAllows(e.msg.sender, sig:setGuard(bytes32, DataTypes.OracleGuardParams).selector);

    _OracleGate.setGuard@withrevert(e, ghostOgCurrencyId, limits);
    bool reverted = lastReverted;

    assert(!allowed => reverted, "a caller the governance refuses cannot retune the guard");
}

// OG-RV-22: setting a registered currency's guard fails for limits past the caps.
rule rvOgSetGuardRefusesLimitsOutsideTheCaps(env e, DataTypes.OracleGuardParams limits) {
    setupOracleGateValidState(e);

    bool withinCaps = ogGuardWithinCaps(limits.bandBps, limits.moveBudgetBps, limits.tauO, limits.tauM,
        limits.tauStale);

    _OracleGate.setGuard@withrevert(e, ghostOgCurrencyId, limits);
    bool reverted = lastReverted;

    assert(!withinCaps => reverted, "limits past the caps never land through a guard retune");
}

// OG-RV-23: with its window length in range, an allowed guard change within the caps goes through.
rule rvOgSetGuardAdmitsAnAllowedCallerWithinTheCaps(env e, DataTypes.OracleGuardParams limits) {
    setupOracleGateValidState(e);

    bool allowed = ogGovernanceAllows(e.msg.sender, sig:setGuard(bytes32, DataTypes.OracleGuardParams).selector);
    bool withinCaps = ogGuardWithinCaps(limits.bandBps, limits.moveBudgetBps, limits.tauO, limits.tauM,
        limits.tauStale);
    require(allowed, "SCOPE: a caller the governance allows");
    require(withinCaps, "SCOPE: limits inside the caps");

    _OracleGate.setGuard@withrevert(e, ghostOgCurrencyId, limits);
    bool reverted = lastReverted;

    assert(!reverted, "an allowed guard retune within the caps always goes through");
}

// OG-RV-10: setting the band of an unregistered currency fails.
rule rvOgSetBandBpsRefusesAnUnregisteredCurrency(env e, bytes32 id, uint64 value) {
    setupOracleGateValidState(e);

    DataTypes.OracleGateState rowBefore = _OracleGate.currencyState(e, id);
    bool unregistered = rowBefore.acceptedRate == 0;

    _OracleGate.setBandBps@withrevert(e, id, value);
    bool reverted = lastReverted;

    assert(unregistered => reverted, "setBandBps refuses a currency that is not registered");
}

// OG-RV-11: setting a registered currency's band fails exactly for a refused caller or a band out of range.
rule rvOgSetBandBpsRevertsIffRefusedOrOutsideTheCaps(env e, uint64 value) {
    setupOracleGateValidState(e);

    bool allowed = ogGovernanceAllows(e.msg.sender, sig:setBandBps(bytes32, uint64).selector);
    bool withinCaps = ogGuardWithinCaps(value, ghostOgGuardMoveBudgetBps64, ghostOgGuardTauO64, ghostOgGuardTauM64,
        ghostOgGuardTauStale64);

    _OracleGate.setBandBps@withrevert(e, ghostOgCurrencyId, value);
    bool reverted = lastReverted;

    assert(reverted <=> (!allowed || !withinCaps),
        "setBandBps fails exactly on a refused caller or a band past the caps");
}

// OG-RV-12: setting the move budget of an unregistered currency fails.
rule rvOgSetMoveBudgetBpsRefusesAnUnregisteredCurrency(env e, bytes32 id, uint64 value) {
    setupOracleGateValidState(e);

    DataTypes.OracleGateState rowBefore = _OracleGate.currencyState(e, id);
    bool unregistered = rowBefore.acceptedRate == 0;

    _OracleGate.setMoveBudgetBps@withrevert(e, id, value);
    bool reverted = lastReverted;

    assert(unregistered => reverted, "setMoveBudgetBps refuses a currency that is not registered");
}

// OG-RV-13: setting a registered currency's budget fails exactly for a refused caller or a budget out of range.
rule rvOgSetMoveBudgetBpsRevertsIffRefusedOrOutsideTheCaps(env e, uint64 value) {
    setupOracleGateValidState(e);

    bool allowed = ogGovernanceAllows(e.msg.sender, sig:setMoveBudgetBps(bytes32, uint64).selector);
    bool withinCaps = ogGuardWithinCaps(ghostOgGuardBandBps64, value, ghostOgGuardTauO64, ghostOgGuardTauM64,
        ghostOgGuardTauStale64);

    _OracleGate.setMoveBudgetBps@withrevert(e, ghostOgCurrencyId, value);
    bool reverted = lastReverted;

    assert(reverted <=> (!allowed || !withinCaps),
        "setMoveBudgetBps fails exactly on a refused caller or a budget past the caps");
}

// OG-RV-14: setting the allowed age of an unregistered currency fails.
rule rvOgSetTauORefusesAnUnregisteredCurrency(env e, bytes32 id, uint64 value) {
    setupOracleGateValidState(e);

    DataTypes.OracleGateState rowBefore = _OracleGate.currencyState(e, id);
    bool unregistered = rowBefore.acceptedRate == 0;

    _OracleGate.setTauO@withrevert(e, id, value);
    bool reverted = lastReverted;

    assert(unregistered => reverted, "setTauO refuses a currency that is not registered");
}

// OG-RV-24: setting a registered currency's allowed age fails for a caller the governance refuses.
rule rvOgSetTauORefusesACallerTheGovernanceDoesNotAllow(env e, uint64 value) {
    setupOracleGateValidState(e);

    bool allowed = ogGovernanceAllows(e.msg.sender, sig:setTauO(bytes32, uint64).selector);

    _OracleGate.setTauO@withrevert(e, ghostOgCurrencyId, value);
    bool reverted = lastReverted;

    assert(!allowed => reverted, "a caller the governance refuses cannot change the print age");
}

// OG-RV-25: for a permitted caller, an allowed age below the staleness age fails exactly when out of range.
rule rvOgSetTauOBelowTheStalenessAgeRefusesIffOutOfRangeForAnAllowedCaller(env e, uint64 value) {
    setupOracleGateValidState(e);

    bool allowed = ogGovernanceAllows(e.msg.sender, sig:setTauO(bytes32, uint64).selector);
    bool belowStalenessAge = value < ghostOgGuardTauStale64;
    bool withinCaps = ogGuardWithinCaps(ghostOgGuardBandBps64, ghostOgGuardMoveBudgetBps64, value, ghostOgGuardTauM64,
        ghostOgGuardTauStale64);
    require(allowed, "SCOPE: a caller the governance allows");
    require(belowStalenessAge, "SCOPE: an age below the stored staleness age");

    _OracleGate.setTauO@withrevert(e, ghostOgCurrencyId, value);
    bool reverted = lastReverted;

    assert(reverted <=> !withinCaps, "an allowed print age under the staleness age fails exactly out of range");
}

// OG-RV-26: setting a registered currency's allowed age at or above its staleness age fails.
rule rvOgSetTauORefusesAnAgeAtOrAboveTheStalenessAge(env e, uint64 value) {
    setupOracleGateValidState(e);

    bool atOrAboveStalenessAge = value >= ghostOgGuardTauStale64;

    _OracleGate.setTauO@withrevert(e, ghostOgCurrencyId, value);
    bool reverted = lastReverted;

    assert(atOrAboveStalenessAge => reverted, "a print age at or past the staleness age never lands");
}

// OG-RV-16: setting the window length of an unregistered currency fails.
rule rvOgSetTauMRefusesAnUnregisteredCurrency(env e, bytes32 id, uint64 value) {
    setupOracleGateValidState(e);

    DataTypes.OracleGateState rowBefore = _OracleGate.currencyState(e, id);
    bool unregistered = rowBefore.acceptedRate == 0;

    _OracleGate.setTauM@withrevert(e, id, value);
    bool reverted = lastReverted;

    assert(unregistered => reverted, "setTauM refuses a currency that is not registered");
}

// OG-RV-27: setting a registered currency's window length fails for a caller the governance refuses.
rule rvOgSetTauMRefusesACallerTheGovernanceDoesNotAllow(env e, uint64 value) {
    setupOracleGateValidState(e);

    bool allowed = ogGovernanceAllows(e.msg.sender, sig:setTauM(bytes32, uint64).selector);

    _OracleGate.setTauM@withrevert(e, ghostOgCurrencyId, value);
    bool reverted = lastReverted;

    assert(!allowed => reverted, "a caller the governance refuses cannot change the move window");
}

// OG-RV-28: setting a registered currency's window length out of range fails.
rule rvOgSetTauMRefusesAWindowOutsideTheCaps(env e, uint64 value) {
    setupOracleGateValidState(e);

    bool withinCaps = ogGuardWithinCaps(ghostOgGuardBandBps64, ghostOgGuardMoveBudgetBps64, ghostOgGuardTauO64, value,
        ghostOgGuardTauStale64);

    _OracleGate.setTauM@withrevert(e, ghostOgCurrencyId, value);
    bool reverted = lastReverted;

    assert(!withinCaps => reverted, "a move window outside the caps never lands");
}

// OG-RV-29: with its stored window length in range, an allowed in-range window change goes through.
rule rvOgSetTauMAdmitsAnAllowedCallerWithinTheCaps(env e, uint64 value) {
    setupOracleGateValidState(e);

    bool allowed = ogGovernanceAllows(e.msg.sender, sig:setTauM(bytes32, uint64).selector);
    bool withinCaps = ogGuardWithinCaps(ghostOgGuardBandBps64, ghostOgGuardMoveBudgetBps64, ghostOgGuardTauO64, value,
        ghostOgGuardTauStale64);
    require(allowed, "SCOPE: a caller the governance allows");
    require(withinCaps, "SCOPE: a move window inside the caps");

    _OracleGate.setTauM@withrevert(e, ghostOgCurrencyId, value);
    bool reverted = lastReverted;

    assert(!reverted, "an allowed move window within the caps always goes through");
}

// OG-RV-18: setting the staleness age of an unregistered currency fails.
rule rvOgSetTauStaleRefusesAnUnregisteredCurrency(env e, bytes32 id, uint64 value) {
    setupOracleGateValidState(e);

    DataTypes.OracleGateState rowBefore = _OracleGate.currencyState(e, id);
    bool unregistered = rowBefore.acceptedRate == 0;

    _OracleGate.setTauStale@withrevert(e, id, value);
    bool reverted = lastReverted;

    assert(unregistered => reverted, "setTauStale refuses a currency that is not registered");
}

// OG-RV-30: setting a registered currency's staleness age fails for a caller the governance refuses.
rule rvOgSetTauStaleRefusesACallerTheGovernanceDoesNotAllow(env e, uint64 value) {
    setupOracleGateValidState(e);

    bool allowed = ogGovernanceAllows(e.msg.sender, sig:setTauStale(bytes32, uint64).selector);

    _OracleGate.setTauStale@withrevert(e, ghostOgCurrencyId, value);
    bool reverted = lastReverted;

    assert(!allowed => reverted, "a caller the governance refuses cannot change the staleness age");
}

// OG-RV-31: for a permitted caller, a staleness age above the allowed age fails exactly when out of range.
rule rvOgSetTauStaleAboveThePrintAgeRefusesIffOutOfRangeForAnAllowedCaller(env e, uint64 value) {
    setupOracleGateValidState(e);

    bool allowed = ogGovernanceAllows(e.msg.sender, sig:setTauStale(bytes32, uint64).selector);
    bool aboveObservationAge = value > ghostOgGuardTauO64;
    bool withinCaps = ogGuardWithinCaps(ghostOgGuardBandBps64, ghostOgGuardMoveBudgetBps64, ghostOgGuardTauO64,
        ghostOgGuardTauM64, value);
    require(allowed, "SCOPE: a caller the governance allows");
    require(aboveObservationAge, "SCOPE: an age above the stored maximum print age");

    _OracleGate.setTauStale@withrevert(e, ghostOgCurrencyId, value);
    bool reverted = lastReverted;

    assert(reverted <=> !withinCaps, "an allowed staleness age over the print age fails exactly out of range");
}

// OG-RV-32: setting a registered currency's staleness age at or below its allowed age fails.
rule rvOgSetTauStaleRefusesAnAgeAtOrBelowThePrintAge(env e, uint64 value) {
    setupOracleGateValidState(e);

    bool atOrBelowObservationAge = value <= ghostOgGuardTauO64;

    _OracleGate.setTauStale@withrevert(e, ghostOgCurrencyId, value);
    bool reverted = lastReverted;

    assert(atOrBelowObservationAge => reverted, "a staleness age at or under the maximum print age never lands");
}

// OG-RV-20: the gate always answers whether a registered currency's rate is stale.
rule rvOgIsStaleOfTheCurrencyAlwaysAnswers(env e) {
    setupOracleGateValidState(e);

    _OracleGate.isStale@withrevert(e, ghostOgCurrencyId);
    bool reverted = lastReverted;

    assert(!reverted, "the staleness of a registered currency can always be read");
}

// --- access_control ---

// OG-AC-01: a proof request reaches OracleZk only through a call the governance allows.
rule acOgOnlyTheGovernanceBindsAProofRequest(env e, method f, calldataarg args, bytes32 anyId)
filtered { f -> !EXCLUDED_FUNCTION_OG(f) } {
    env eFunc;
    SETUP_OG(e, eFunc);

    address zk = _OracleGate.zk();
    bool allowed = ogGovernanceAllows(e.msg.sender, f.selector);
    mathint bindsBefore = ghostOzCvlRegisterCount[zk][anyId];

    f(eFunc, args);

    mathint bindsAfter = ghostOzCvlRegisterCount[zk][anyId];

    assert(bindsAfter != bindsBefore => allowed, "only a caller the governance allows binds a proof request");
}

// OG-AC-02: no call the governance refuses can change a currency's guard.
rule acOgOnlyTheGovernanceRetunesTheGuard(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_OG(f) } {
    env eFunc;
    SETUP_OG(e, eFunc);

    bool allowed = ogGovernanceAllows(e.msg.sender, f.selector);
    mathint bandBefore = ghostOgGuardBandBps64;
    mathint budgetBefore = ghostOgGuardMoveBudgetBps64;
    mathint tauOBefore = ghostOgGuardTauO64;
    mathint tauMBefore = ghostOgGuardTauM64;
    mathint tauStaleBefore = ghostOgGuardTauStale64;

    f(eFunc, args);

    mathint bandAfter = ghostOgGuardBandBps64;
    mathint budgetAfter = ghostOgGuardMoveBudgetBps64;
    mathint tauOAfter = ghostOgGuardTauO64;
    mathint tauMAfter = ghostOgGuardTauM64;
    mathint tauStaleAfter = ghostOgGuardTauStale64;
    bool retuned = bandAfter != bandBefore || budgetAfter != budgetBefore || tauOAfter != tauOBefore
        || tauMAfter != tauMBefore || tauStaleAfter != tauStaleBefore;

    assert(retuned => allowed, "only a caller the governance allows retunes the guard");
}

// OG-AC-03: a currency can be registered only through a call the governance permits.
rule acOgOnlyTheGovernanceRegistersACurrency(env e, method f, calldataarg args, bytes32 anyId)
filtered { f -> !EXCLUDED_FUNCTION_OG(f) } {
    env eFunc;
    SETUP_OG(e, eFunc);

    bool allowed = ogGovernanceAllows(e.msg.sender, f.selector);
    DataTypes.OracleGateState rowBefore = _OracleGate.currencyState(e, anyId);
    mathint rateBefore = rowBefore.acceptedRate;

    f(eFunc, args);

    DataTypes.OracleGateState rowAfter = _OracleGate.currencyState(e, anyId);
    mathint rateAfter = rowAfter.acceptedRate;

    assert(rateBefore == 0 && rateAfter != 0 => allowed, "only a caller the governance allows registers a currency");
}

// --- high_level, continued ---

// OG-HL-26: for an unregistered currency, the staleness check always answers stale.
rule hlOgAnUnregisteredCurrencyReadsAsStale(env e) {
    setupOracleGateCore(e);
    requireInvariant unregisteredCurrencyHasAnEmptyRow(e);

    bool unregistered = ghostOgAcceptedRate128 == 0;

    bool stale = _OracleGate.isStale(e, ghostOgCurrencyId);

    assert(unregistered => stale, "a currency the gate never registered reads as stale");
}
