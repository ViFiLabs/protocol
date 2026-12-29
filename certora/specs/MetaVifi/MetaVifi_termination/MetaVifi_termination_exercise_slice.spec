// A termination's exercise pays the hub one dollar per token burned. Own file: it runs on the exercise harness.

import "../../shared/math.spec";
import "../../shared/tokens/SplitLeg_cvl.spec";
import "../setup/termination/MetaVifi_termination_exercise_slice_definitions.spec";

// MV-HL-206: a termination's exercise moves one dollar per RT burned, rounded down, from escrow to hub.
// NOTE: Proved on a copy of the lines, checked by a script, not on the function.
// NOTE: The run that its emptiness check found burns nothing and pays the hub nothing: no RT exists there.
rule hlMvTerminationExercisePaysTheHubADollarPerBurnedRedemptionToken(env e, bytes32 id, uint256 rate) {
    requireExerciseLegsOverThisCore(id);
    address rt = _Exercise.redemptionTokenOf(id);
    mathint escrowBefore = _Exercise.escrowOf(id);
    mathint hubBefore = _Exercise.hubOf(id);
    mathint redemptionSupplyBefore = ghostERC20TotalSupply256[rt];

    _Exercise.exercise(e, id, rate);

    mathint taken = escrowBefore - _Exercise.escrowOf(id);
    assert(taken == (redemptionSupplyBefore - ghostERC20TotalSupply256[rt]) / 1000000000000
        && _Exercise.hubOf(id) - hubBefore == taken,
        "the escrow falls and the hub rises by the burned RT at a dollar each");
}
