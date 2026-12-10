// Gate invariants: band, budget, ages, window and spent moves in bounds; acceptances dated in order. Own file: the others import it.

import "setup/OracleGate_base.spec";
import "setup/OracleGate_definitions.spec";
// The fix chain's pending row, which two invariants below read in their induction step.
import "setup/OracleGate_pending_row.spec";

// OG-VS-01: a registered currency's band is never below the smallest band the gate allows.
invariant registeredBandAtLeastMinimum(env e)
    ghostOgAcceptedRate128 != 0 => ghostOgGuardBandBps64 >= _OracleGate.BAND_BPS_MIN()
filtered { f -> !EXCLUDED_FUNCTION_VS_OG(f) } { preserved with (env eFunc) { SETUP_VS_OG(e, eFunc); } }

// OG-VS-02: a registered currency's band never exceeds the widest band the gate allows.
invariant registeredBandAtMostMaximum(env e)
    ghostOgAcceptedRate128 != 0 => ghostOgGuardBandBps64 <= _OracleGate.BAND_BPS_MAX()
filtered { f -> !EXCLUDED_FUNCTION_VS_OG(f) } { preserved with (env eFunc) { SETUP_VS_OG(e, eFunc); } }

// OG-VS-03: a registered currency's move budget per window is never below the smallest budget the gate allows.
invariant registeredMoveBudgetAtLeastMinimum(env e)
    ghostOgAcceptedRate128 != 0 => ghostOgGuardMoveBudgetBps64 >= _OracleGate.MOVE_BPS_MIN()
filtered { f -> !EXCLUDED_FUNCTION_VS_OG(f) } { preserved with (env eFunc) { SETUP_VS_OG(e, eFunc); } }

// OG-VS-04: a registered currency's move budget per window never exceeds the largest budget the gate allows.
invariant registeredMoveBudgetAtMostMaximum(env e)
    ghostOgAcceptedRate128 != 0 => ghostOgGuardMoveBudgetBps64 <= _OracleGate.MOVE_BPS_MAX()
filtered { f -> !EXCLUDED_FUNCTION_VS_OG(f) } { preserved with (env eFunc) { SETUP_VS_OG(e, eFunc); } }

// OG-VS-05: a registered currency's maximum print age is never below the shortest age the gate allows.
invariant registeredObservationAgeAtLeastMinimum(env e)
    ghostOgAcceptedRate128 != 0 => ghostOgGuardTauO64 >= _OracleGate.TAU_O_MIN()
filtered { f -> !EXCLUDED_FUNCTION_VS_OG(f) } { preserved with (env eFunc) { SETUP_VS_OG(e, eFunc); } }

// OG-VS-06: a registered currency's maximum print age never exceeds the longest age the gate allows.
invariant registeredObservationAgeAtMostMaximum(env e)
    ghostOgAcceptedRate128 != 0 => ghostOgGuardTauO64 <= _OracleGate.TAU_O_MAX()
filtered { f -> !EXCLUDED_FUNCTION_VS_OG(f) } { preserved with (env eFunc) { SETUP_VS_OG(e, eFunc); } }

// OG-VS-07: a registered currency's move window is never shorter than the shortest window the gate allows.
invariant registeredMoveWindowAtLeastMinimum(env e)
    ghostOgAcceptedRate128 != 0 => ghostOgGuardTauM64 >= _OracleGate.TAU_M_MIN()
filtered { f -> !EXCLUDED_FUNCTION_VS_OG(f) } { preserved with (env eFunc) { SETUP_VS_OG(e, eFunc); } }

// OG-VS-08: a registered currency's move window is never longer than the longest window the gate allows.
invariant registeredMoveWindowAtMostMaximum(env e)
    ghostOgAcceptedRate128 != 0 => ghostOgGuardTauM64 <= _OracleGate.TAU_M_MAX()
filtered { f -> !EXCLUDED_FUNCTION_VS_OG(f) } { preserved with (env eFunc) { SETUP_VS_OG(e, eFunc); } }

// OG-VS-09: a registered currency's staleness age is never below the shortest age the gate allows.
invariant registeredStalenessAgeAtLeastMinimum(env e)
    ghostOgAcceptedRate128 != 0 => ghostOgGuardTauStale64 >= _OracleGate.TAU_STALE_MIN()
filtered { f -> !EXCLUDED_FUNCTION_VS_OG(f) } { preserved with (env eFunc) { SETUP_VS_OG(e, eFunc); } }

// OG-VS-10: a registered currency's staleness age never exceeds the longest age the gate allows.
invariant registeredStalenessAgeAtMostMaximum(env e)
    ghostOgAcceptedRate128 != 0 => ghostOgGuardTauStale64 <= _OracleGate.TAU_STALE_MAX()
filtered { f -> !EXCLUDED_FUNCTION_VS_OG(f) } { preserved with (env eFunc) { SETUP_VS_OG(e, eFunc); } }

// OG-VS-11: a registered currency's staleness age is always longer than its maximum print age.
invariant registeredStalenessAgeExceedsObservationAge(env e)
    ghostOgAcceptedRate128 != 0 => ghostOgGuardTauStale64 > ghostOgGuardTauO64
filtered { f -> !EXCLUDED_FUNCTION_VS_OG(f) } { preserved with (env eFunc) { SETUP_VS_OG(e, eFunc); } }

// OG-VS-12: a currency whose move window has started has a positive accepted rate.
invariant startedWindowImpliesPositiveRate(env e)
    ghostOgWindowEnd64 != 0 => ghostOgAcceptedRate128 != 0
filtered { f -> !EXCLUDED_FUNCTION_VS_OG(f) } { preserved with (env eFunc) { SETUP_VS_OG(e, eFunc); } }

// OG-VS-13: the gate never records an acceptance later than the current block.
invariant acceptanceNotAfterNow(env e)
    ghostOgAcceptedAt64 <= e.block.timestamp
filtered { f -> !EXCLUDED_FUNCTION_VS_OG(f) } { preserved with (env eFunc) { SETUP_VS_OG(e, eFunc); } }

// OG-VS-14: a registered currency's last acceptance time is at least the assumed earliest block time.
invariant registeredAcceptanceAboveEnvFloor(env e)
    ghostOgAcceptedRate128 != 0 => ghostOgAcceptedAt64 >= MIN_BLOCK_TIMESTAMP()
filtered { f -> !EXCLUDED_FUNCTION_VS_OG(f) } { preserved with (env eFunc) {
    requireInvariant pendingPrintSignedByItsDeadlineAboveTheFloor(e);
    SETUP_VS_OG(e, eFunc);
} }

// OG-VS-15: the signed time behind the accepted rate is never later than the acceptance itself.
invariant acceptedPublicationNotAfterAcceptance(env e)
    ghostOgAcceptedPublishedAt64 <= ghostOgAcceptedAt64
filtered { f -> !EXCLUDED_FUNCTION_VS_OG(f) } { preserved with (env eFunc) {
    requireInvariant pendingPrintSignedByItsDeadlineAboveTheFloor(e);
    SETUP_VS_OG(e, eFunc);
} }

// OG-VS-16: a price update is accepted within the gate's longest allowed age after its signed time.
invariant acceptedPrintObservedWithinLongestAgeOfAcceptance(env e)
    ghostOgAcceptedPublishedAt64 != 0 => ghostOgAcceptedAt64 <= ghostOgAcceptedPublishedAt64 + _OracleGate.TAU_O_MAX()
filtered { f -> !EXCLUDED_FUNCTION_VS_OG(f) } { preserved with (env eFunc) {
    requireInvariant registeredObservationAgeAtMostMaximum(e);
    SETUP_VS_OG(e, eFunc);
} }

// OG-VS-17: a registered currency's current move window always ends after its last acceptance.
invariant registeredAcceptanceBeforeWindowEnd(env e)
    ghostOgAcceptedRate128 != 0 => ghostOgAcceptedAt64 < ghostOgWindowEnd64
filtered { f -> !EXCLUDED_FUNCTION_VS_OG(f) } { preserved with (env eFunc) { SETUP_VS_OG(e, eFunc); } }

// OG-VS-18: a registered currency's move window ends at most the longest window the gate allows after now.
invariant registeredWindowEndWithinLongestWindowOfNow(env e)
    ghostOgAcceptedRate128 != 0 => ghostOgWindowEnd64 <= e.block.timestamp + _OracleGate.TAU_M_MAX()
filtered { f -> !EXCLUDED_FUNCTION_VS_OG(f) } { preserved with (env eFunc) {
    requireInvariant registeredMoveWindowAtMostMaximum(e);
    SETUP_VS_OG(e, eFunc);
} }

// OG-VS-19: the moves spent in a window never exceed the largest move budget the gate allows.
invariant spentMoveBudgetAtMostLargestBudget(env e)
    ghostOgMoveAccumBps64 <= _OracleGate.MOVE_BPS_MAX()
filtered { f -> !EXCLUDED_FUNCTION_VS_OG(f) } { preserved with (env eFunc) {
    requireInvariant registeredMoveBudgetAtMostMaximum(e);
    SETUP_VS_OG(e, eFunc);
} }

// OG-VS-20: moves are spent in a window only once a price update has been accepted.
invariant spentMoveBudgetImpliesAnAcceptedPrint(env e)
    ghostOgMoveAccumBps64 != 0 => ghostOgAcceptedPublishedAt64 != 0
filtered { f -> !EXCLUDED_FUNCTION_VS_OG(f) } { preserved with (env eFunc) { SETUP_VS_OG(e, eFunc); } }

// OG-VS-23: an unregistered currency holds no guard, clocks, window or spent moves.
invariant unregisteredCurrencyHasAnEmptyRow(env e)
    ghostOgAcceptedRate128 == 0 => (ghostOgGuardBandBps64 == 0 && ghostOgGuardMoveBudgetBps64 == 0
        && ghostOgGuardTauO64 == 0 && ghostOgGuardTauM64 == 0 && ghostOgGuardTauStale64 == 0
        && ghostOgAcceptedAt64 == 0 && ghostOgAcceptedPublishedAt64 == 0 && ghostOgWindowEnd64 == 0
        && ghostOgMoveAccumBps64 == 0)
filtered { f -> !EXCLUDED_FUNCTION_VS_OG(f) } { preserved with (env eFunc) { SETUP_VS_OG(e, eFunc); } }

// OG-VS-33: an accepted or a waiting rate, when set, lies strictly between the rate floor and the rate ceiling.
invariant acceptedAndPendingRatesInsideTheAdmittedRange(env e)
    (ghostOgAcceptedRate128 != 0 => (ghostOgAcceptedRate128 > _OracleGate.RATE_FLOOR()
        && ghostOgAcceptedRate128 < _OracleGate.RATE_CEILING()))
    && (ghostOgPendingRate128 != 0 => (ghostOgPendingRate128 > _OracleGate.RATE_FLOOR()
        && ghostOgPendingRate128 < _OracleGate.RATE_CEILING()))
filtered { f -> !EXCLUDED_FUNCTION_VS_OG(f) } { preserved with (env eFunc) { SETUP_VS_OG(e, eFunc); } }
