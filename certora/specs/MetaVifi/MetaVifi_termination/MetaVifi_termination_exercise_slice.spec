// A termination's exercise pays the hub one dollar per token burned. Own file: it runs on the exercise harness.

import "../../shared/math.spec";
import "../../shared/tokens/SplitLeg_cvl.spec";
import "../setup/termination/MetaVifi_termination_exercise_slice_definitions.spec";

// MV-UT-76: a termination's exercise pays the hub one escrow dollar per redemption token burned, rounded down.
// NOTE: Proved on a copy of the lines, checked by a script, not on the function.
rule utMvTerminationExercisePaysTheHubADollarPerBurnedRedemptionToken(env e, bytes32 id, uint256 rate) {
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
