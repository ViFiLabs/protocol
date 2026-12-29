// The swaps' frame for the exposure ramp. Own file: a rule with no setup, run one swap per conf.

import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";

// MV-VT-51: no swap moves the exposure ramp fixed at construction.
// NOTE: No setup and no premise: from any state, the four ramp fields after the swap are the ones before it.
rule vtMvASwapNeverMovesTheRamp(env e, method f, calldataarg args)
filtered {
    f -> f.selector == sig:expansion(bytes32, int256, address, bytes).selector
        || f.selector == sig:contraction(bytes32, int256, address, bytes).selector
} {
    mathint initialBefore = ghostMvAycRampInitialBps256;
    mathint stepBefore = ghostMvAycRampStepBps256;
    mathint ceilingBefore = ghostMvAycRampCeilingBps256;
    mathint windowBefore = ghostMvAycRampWindow256;

    f(e, args);

    assert(ghostMvAycRampInitialBps256 == initialBefore && ghostMvAycRampStepBps256 == stepBefore
        && ghostMvAycRampCeilingBps256 == ceilingBefore && ghostMvAycRampWindow256 == windowBefore,
        "no swap moves the exposure ramp");
}
