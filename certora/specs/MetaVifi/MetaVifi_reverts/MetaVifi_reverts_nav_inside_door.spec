// The NAV cannot be read inside a running call. Own file: by topic only; it could join reverts_hub_and_binders.

import "../setup/core/MetaVifi_reverts_definitions.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";

// MV-RV-134: the protocol's NAV cannot be read while a protocol function is running.
rule rvMvNavRefusesInsideACoreDoor(env e) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();
    mvStartInsideACoreDoor();

    _MetaVifi.nav@withrevert(e);
    bool reverted = lastReverted;

    assert(reverted, "no nav is read while a core door is still running");
}
