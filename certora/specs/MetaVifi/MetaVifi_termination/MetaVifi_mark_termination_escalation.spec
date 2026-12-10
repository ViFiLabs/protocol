// A yield mark that finds an unabsorbed loss can escalate into the raise. Own file: its own escalation cuts.

import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/termination/MetaVifi_mark_termination_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
import "../setup/termination/MetaVifi_mark_termination_cuts.spec";
import "../setup/termination/MetaVifi_mark_termination_escalation_cuts.spec";

// --- reachability ---

// MV-RC-16: a yield mark that finds a loss its ledgers cannot absorb can escalate into the raise.
rule rcMvAMarkWithAShortfallCanEscalateIntoTheRaise(env e) {
    setupMetaVifiValidState(e);
    require(!ghostMvRaiseEntered, "SCOPE: binds the raise flag to this call: it starts unset");

    _MetaVifi.markYield(e);

    satisfy(ghostMvRaiseEntered, "a mark with a loss past its ledgers escalates into the raise");
}
