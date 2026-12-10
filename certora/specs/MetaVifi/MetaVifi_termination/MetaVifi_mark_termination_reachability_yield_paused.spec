// A yield mark can complete in a pause. Own file: by topic only; it could join mark_termination_declaration.

import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/termination/MetaVifi_mark_termination_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
import "../setup/termination/MetaVifi_mark_termination_cuts.spec";

// MV-RC-42: a yield mark can complete while the protocol and its currency are both paused.
// NOTE: The scene's mark writes nothing, so the witness may book no yield.
rule rcMvMarkYieldRunsWhilePaused(env e) {
    setupMetaVifiValidState(e);
    bool bothPaused = to_mathint(e.block.timestamp) < ghostMvPausedUntil256
        && to_mathint(e.block.timestamp) < ghostMvOnePausedUntilOf256;

    _MetaVifi.markYield(e);

    satisfy(bothPaused, "the keeper's mark runs through a protocol pause and a currency pause");
}
