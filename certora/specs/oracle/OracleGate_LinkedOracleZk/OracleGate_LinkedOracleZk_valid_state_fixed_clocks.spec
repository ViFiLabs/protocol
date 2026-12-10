// The waiting print's clocks and order, on the joint scene with OracleZk's own code. Own file: it loads the fixed gate's clock definitions.

import "OracleGate_LinkedOracleZk_valid_state.spec";
import "../OracleGate/OracleGate_valid_state_fixed_clocks.spec";

// The fixed clocks' invariants and the stored print's order on the joint scene, OracleZk running its own code.

// GZ-VS-29: a print waiting to go live is due at most the longest print age and one delay after its signed time.
use invariant pendingDeadlineWithinTheLongestAgeAndOneDelayOfItsSignature;

// GZ-VS-18a: a registered currency's live rate went live before its move window ends, unless that window has ended.
use invariant registeredAcceptanceBeforeWindowEndUnlessTheWindowEnded;

// GZ-VS-30: a print waiting to go live was signed after the print behind the live rate.
invariant pendingPrintSignedAfterTheLiveOneAcrossOracleZk(env e)
    ghostOgPendingRate128 != 0 => ghostOgPendingPublishedAt64 > ghostOgAcceptedPublishedAt64
filtered { f -> !EXCLUDED_FUNCTION_GZ(f) } { preserved with (env eFunc) { SETUP_CORE_GZ(e, eFunc); } }

// GZ-VS-01a: while OracleZk holds a print, the gate's live and waiting prints are never newer than it.
// NOTE: A rebind deletes OracleZk's print, and a proof is ordered against the gate's floor, not the stored print.
invariant acceptedAndWaitingPrintsNotAheadOfTheStoredPrint(env e)
    ghostOzPrintPublishedAt64 != 0 => (ghostOgAcceptedPublishedAt64 <= ghostOzPrintPublishedAt64
        && (ghostOgPendingRate128 != 0 => ghostOgPendingPublishedAt64 <= ghostOzPrintPublishedAt64))
filtered { f -> !EXCLUDED_FUNCTION_GZ(f) } { preserved with (env eFunc) {
    requireInvariant pendingPrintSignedAfterTheLiveOneAcrossOracleZk(e);
    SETUP_CORE_GZ(e, eFunc);
} }

