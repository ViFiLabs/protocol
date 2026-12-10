// A declared termination on a lapsed co-sign is refused. Own file: keeps the mark and termination files as they are.

import "MetaVifi_reverts_mark_termination.spec";
import "../setup/termination/MetaVifi_mark_termination_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
import "../setup/termination/MetaVifi_mark_termination_cuts.spec";

// The PoolManager model's removal tie is off on this runner: the pull runs as written, bounded by what the model pays.
override function pmCoreRemovalBeforeCVL(address caller, address currency0, address currency1, mathint liquidityDelta)
    returns bool {
    return false;
}

// The seven days a Guardian's co-sign counts for, MetaVifi's COSIGN_LAPSE.
definition COSIGN_LAPSE_MV_CVL() returns mathint = 604800;

// --- reverts ---

// MV-RV-70a: a declared termination is refused once the currency's co-sign is seven days old.
rule rvMvDeclareTerminationRefusesALapsedCosign(env e, bytes32 id) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    bool lapsed = VALID_CURRENCY(id) && ghostMvOneCosignedAtOf256 != 0
        && e.block.timestamp - ghostMvOneCosignedAtOf256 >= COSIGN_LAPSE_MV_CVL();

    _MetaVifi.declareTermination@withrevert(e, id);
    bool reverted = lastReverted;

    assert(lapsed => reverted, "a co-sign counts for seven days only");
}
