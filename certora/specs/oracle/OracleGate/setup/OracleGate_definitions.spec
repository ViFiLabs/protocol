// The helper functions of the OracleGate valid state spec, which imports this file.

// On the fix's chain a print goes live at its deadline and is charged while it waits: three invariants that assume
// otherwise are left to the chain's valid-state run, and the pending row's two invariants are required with the rest.
function requireOracleGateInvariants(env e) {
    requireInvariant registeredBandAtLeastMinimum(e);
    requireInvariant registeredBandAtMostMaximum(e);
    requireInvariant registeredMoveBudgetAtLeastMinimum(e);
    requireInvariant registeredMoveBudgetAtMostMaximum(e);
    requireInvariant registeredObservationAgeAtLeastMinimum(e);
    requireInvariant registeredObservationAgeAtMostMaximum(e);
    requireInvariant registeredMoveWindowAtLeastMinimum(e);
    requireInvariant registeredMoveWindowAtMostMaximum(e);
    requireInvariant registeredStalenessAgeAtLeastMinimum(e);
    requireInvariant registeredStalenessAgeAtMostMaximum(e);
    requireInvariant registeredStalenessAgeExceedsObservationAge(e);
    requireInvariant startedWindowImpliesPositiveRate(e);
    requireInvariant acceptanceNotAfterNow(e);
    requireInvariant registeredAcceptanceAboveEnvFloor(e);
    requireInvariant acceptedPublicationNotAfterAcceptance(e);
    requireInvariant registeredWindowEndWithinLongestWindowOfNow(e);
    requireInvariant spentMoveBudgetAtMostLargestBudget(e);
    requireInvariant pendingPrintSignedByItsDeadlineAboveTheFloor(e);
    requireInvariant pendingChargeWithinTheSpentMovesOfItsWindow(e);
}

function setupOracleGateValidState(env e) {
    setupOracleGate(e);
    requireOracleGateInvariants(e);
}

function SETUP_OG(env e, env eFunc) {
    requireSameEnv(e, eFunc);
    setupOracleGate(e);
}

function SETUP_CORE_OG(env e, env eFunc) {
    requireSameEnv(e, eFunc);
    setupOracleGateCore(e);
}

function SETUP_FULL_OG(env e, env eFunc) {
    requireSameEnv(e, eFunc);
    setupOracleGate(e);
    requireOracleGateInvariants(e);
}
