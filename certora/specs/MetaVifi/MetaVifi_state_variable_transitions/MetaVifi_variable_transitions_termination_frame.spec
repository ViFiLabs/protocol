// A contraction's frame for the termination flag and the locked claim rate. Own file: no setup, the contraction alone.

import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";

// --- variable_transitions ---

// MV-VT-55: a contraction never moves the currency's termination flag or its locked claim rate.
// NOTE: No setup and no premise: from any state, the flag and the rate after the contraction are the ones before it.
rule vtMvAContractionLeavesTheTerminationFlagAndRate(env e, method f, calldataarg args)
filtered { f -> f.selector == sig:contraction(bytes32, int256, address, bytes).selector } {
    bool terminatedBefore = ghostMvOneCurrencyTerminated;
    mathint lockedRateBefore = ghostMvOneCurrencyLockedD256;

    f(e, args);

    assert(ghostMvOneCurrencyTerminated == terminatedBefore && ghostMvOneCurrencyLockedD256 == lockedRateBefore,
        "no contraction moves the termination flag or the locked claim rate");
}
