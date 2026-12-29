// Entry file for the oracle read count at the mark calls. Own file: each run verifies one entry file.

import "MetaVifi_variable_transitions_oracle_reads.spec";
import "../setup/termination/MetaVifi_mark_termination_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
import "../setup/termination/MetaVifi_mark_termination_cuts.spec";

// The PoolManager model's removal tie is off on this runner: the pull runs as written, bounded by what the model pays.
override function pmCoreRemovalBeforeCVL(address caller, address currency0, address currency1, mathint liquidityDelta)
    returns bool {
    return false;
}

// The gate's staleness formula as imported, which also counts the read; an override binds only in the verify spec.
override function ogIsStaleCVL(address gate, bytes32 currencyId, env e) returns bool {
    ghostMvStaleReads = ghostMvStaleReads + 1;
    return e.block.timestamp - ghostOgCvlAcceptedAt64[gate][currencyId] > ghostOgCvlTauStale64[gate][currencyId];
}

// SCOPE: each conf runs one function: markYield, writeDown, realizeForLoss, declareTermination or enforceTermination
use rule vtMvOnlySwapsAndPricePostsAskTheOracle;
