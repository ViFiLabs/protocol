// Which calls may lower the parked redemption tokens. Own file: its own models of the airlock and waterfall.

import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
// TRUSTED: conf cuts setFactory, setKeeper, setVault from every property
import "../setup/core/MetaVifi_baseline_cuts.spec";

// The functions the parked redemption tokens may fall at in this scene: both swaps and both depth functions; the loss
// realization, which exercises through the depth removal, and the termination functions leave it.
definition PARKED_REDEMPTION_DOOR_MV(method f) returns bool =
    f.selector == sig:expansion(bytes32, int256, address, bytes).selector
    || f.selector == sig:contraction(bytes32, int256, address, bytes).selector
    || f.selector == sig:addDepth(bytes32, uint256).selector
    || f.selector == sig:removeDepth(bytes32, uint256).selector;

// MV-HL-37: apart from swaps, depth moves and registration, no function checked here lowers the parked RT.
// UNSAFE: registration, markYield, writeDown, realizeForLoss and both terminations are not checked; we lose those calls
rule hlMvParkedRedemptionFallsOnlyAtSwapsDepthMovesRealizationAndTermination(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) && !PARKED_REDEMPTION_DOOR_MV(f) } {
    SETUP_MV(e, e);

    mathint parkedBefore = ghostMvOneCurrencyZR256;

    f(e, args);

    assert(ghostMvOneCurrencyZR256 >= parkedBefore, "no other door takes a redemption token off the parked book");
}
