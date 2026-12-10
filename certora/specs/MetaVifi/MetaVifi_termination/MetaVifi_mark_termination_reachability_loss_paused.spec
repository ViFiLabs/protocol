// A loss realization can complete in a pause. Own file: by topic only; it could join mark_termination_declaration.

import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/termination/MetaVifi_mark_termination_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
import "../setup/termination/MetaVifi_mark_termination_cuts.spec";

// MV-RC-43: a loss realization can complete while the protocol and its currency are both paused.
// NOTE: The scene's loss and pulls are free, so the raise may realize nothing.
rule rcMvRealizeForLossRunsWhilePaused(env e) {
    setupMetaVifiValidState(e);
    bool bothPaused = to_mathint(e.block.timestamp) < ghostMvPausedUntil256
        && to_mathint(e.block.timestamp) < ghostMvOnePausedUntilOf256;

    _MetaVifi.realizeForLoss(e);

    satisfy(bothPaused, "the keeper's raise runs through a protocol pause and a currency pause");
}
