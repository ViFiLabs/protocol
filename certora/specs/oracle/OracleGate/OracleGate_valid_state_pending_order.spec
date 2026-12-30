// A waiting print is signed after the live one, due after it went live, held only for registered currencies. Own file: by topic only.

import "OracleGate_valid_state.spec";
import "setup/OracleGate_solo.spec";
import "setup/OracleGate_properties_definitions.spec";

// The pins on this scene's models; an override binds only in the spec a conf verifies.
override function setupOracleGateModels() {
    setupOracleGateNeighbours();
}

// OG-VS-25: a print waiting to go live was signed after the print behind the live rate.
invariant pendingPrintSignedAfterTheLiveOne(env e)
    ghostOgPendingRate128 != 0 => ghostOgPendingPublishedAt64 > ghostOgAcceptedPublishedAt64
filtered { f -> !EXCLUDED_FUNCTION_VS_OG(f) } { preserved with (env eFunc) { SETUP_VS_OG(e, eFunc); } }

// OG-VS-26: a waiting print's deadline is later than the moment the live rate went live.
invariant pendingDeadlineAfterTheLiveClock(env e)
    ghostOgPendingRate128 != 0 => ghostOgPendingDeadline64 > ghostOgAcceptedAt64
filtered { f -> !EXCLUDED_FUNCTION_VS_OG(f) } { preserved with (env eFunc) {
    requireInvariant acceptanceNotAfterNow(e);
    SETUP_VS_OG(e, eFunc);
} }

// OG-VS-27: a currency the gate never registered holds no print waiting to go live.
invariant unregisteredCurrencyHoldsNoPendingPrint(env e)
    ghostOgAcceptedRate128 == 0 => ghostOgPendingRate128 == 0
filtered { f -> !EXCLUDED_FUNCTION_VS_OG(f) } { preserved with (env eFunc) { SETUP_VS_OG(e, eFunc); } }

// OG-VS-35: a print waiting to go live was signed after every print a rebind dropped.
invariant pendingPrintSignedAfterTheDroppedOne(env e)
    ghostOgPendingRate128 != 0 => ghostOgPendingPublishedAt64 > ghostOgDroppedPublishedAt64[ghostOgCurrencyId]
filtered { f -> !EXCLUDED_FUNCTION_VS_OG(f) } { preserved with (env eFunc) { SETUP_VS_OG(e, eFunc); } }
