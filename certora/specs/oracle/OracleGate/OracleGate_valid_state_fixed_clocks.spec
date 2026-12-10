// Waiting prints go live within the age cap plus one delay, and before their move window ends. Own file: its own clock definitions.

import "OracleGate_valid_state.spec";
import "setup/OracleGate_fixed_clocks_definitions.spec";

// The fixed gate's clocks: a waiting print is dated by its deadline when it goes live, one delay after its poke.

// OG-VS-28: a print waiting to go live is due at most the longest print age and one delay after its signed time.
invariant pendingDeadlineWithinTheLongestAgeAndOneDelayOfItsSignature(env e)
    ghostOgPendingRate128 != 0 => ghostOgPendingDeadline64
        <= ghostOgPendingPublishedAt64 + _OracleGate.TAU_O_MAX() + _OracleGate.ACTIVATION_DELAY()
filtered { f -> !EXCLUDED_FUNCTION_VS_OG(f) } { preserved with (env eFunc) {
    requireInvariant registeredObservationAgeAtMostMaximum(e);
    SETUP_VS_OG(e, eFunc);
} }

// OG-VS-16a: a price update goes live within the gate's longest allowed age and one delay after its signed time.
// NOTE: The fixed gate dates a waiting print's acceptance at its deadline, one delay after the poke that judged it.
invariant acceptedPrintObservedWithinTheLongestAgeAndOneDelayOfAcceptance(env e)
    ghostOgAcceptedPublishedAt64 != 0 => ghostOgAcceptedAt64
        <= ghostOgAcceptedPublishedAt64 + _OracleGate.TAU_O_MAX() + _OracleGate.ACTIVATION_DELAY()
filtered { f -> !EXCLUDED_FUNCTION_VS_OG(f) } { preserved with (env eFunc) {
    requireInvariant registeredObservationAgeAtMostMaximum(e);
    requireInvariant pendingDeadlineWithinTheLongestAgeAndOneDelayOfItsSignature(e);
    SETUP_VS_OG(e, eFunc);
} }

// OG-VS-17a: a registered currency's live rate went live before its move window ends, unless that window has ended.
// NOTE: An activation dates the live rate at its deadline, and a door that rejects or rebinds rolls no window.
invariant registeredAcceptanceBeforeWindowEndUnlessTheWindowEnded(env e)
    ghostOgAcceptedRate128 != 0 => (ghostOgAcceptedAt64 < ghostOgWindowEnd64
        || ghostOgWindowEnd64 <= e.block.timestamp)
filtered { f -> !EXCLUDED_FUNCTION_VS_OG(f) } { preserved with (env eFunc) {
    requireInvariant acceptanceNotAfterNow(e);
    SETUP_VS_OG(e, eFunc);
} }
