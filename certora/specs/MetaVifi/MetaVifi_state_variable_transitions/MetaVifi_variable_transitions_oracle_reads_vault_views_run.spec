// Entry file for the oracle read count, the vault's views free, the set-once setters out. Own file: its override.

import "MetaVifi_variable_transitions_oracle_reads.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";
// TRUSTED: conf cuts setFactory, setKeeper, setVault from every property
import "../setup/core/MetaVifi_vault_views_nondet.spec";

// The gate's staleness formula as imported, which also counts the read; an override binds only in the verify spec.
override function ogIsStaleCVL(address gate, bytes32 currencyId, env e) returns bool {
    ghostMvStaleReads = ghostMvStaleReads + 1;
    return e.block.timestamp - ghostOgCvlAcceptedAt64[gate][currencyId] > ghostOgCvlTauStale64[gate][currencyId];
}

// The setup binds the vault, factory and keeper, so each setter reverts on its first line, as the binders-once-set
// rules state; the mark calls run on the mark runner, one conf each.

// SCOPE: the read count's conf leaves out expansion and contraction too
use rule vtMvOnlySwapsAndPricePostsAskTheOracle;
use rule rcMvAnExpansionCanAskTheOracle;
