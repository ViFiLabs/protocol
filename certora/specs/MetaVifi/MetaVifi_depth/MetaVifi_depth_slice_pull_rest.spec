// A pull goes a unit at most past what parked books cannot exercise. Own file: depth_slice_removal_tie, unlike its harness mates.

import "../../shared/math.spec";
import "../../shared/bitops.spec";
import "../../shared/libraries/FullMath.spec";
import "../../shared/libraries/TickMath.spec";
import "../../shared/libraries/ExitMath.spec";
import "../../shared/tokens/SplitLeg_cvl.spec";
import "../../shared/models/PoolManager_cvl.spec";
import "../setup/depth/MetaVifi_depth_slice_pull_rest_definitions.spec";
import "../setup/depth/MetaVifi_depth_slice_removal_tie.spec";

// MV-HL-217: a depth removal pulls from the pool at most the parked books' shortfall, plus one.
// NOTE: The pool is the currency's own, opened with no fee and closed to donations; any tick spacing.
// TRUSTED: v4 pays a removal the floored legs of its liquidity
rule hlMvRemoveDepthPullsFromThePoolOnlyForTheRest(env e, bytes32 id, uint256 rOut) {
    mvPullRestPoolOfTheCurrency(id);
    ghostDepthTieId = id;
    mathint poolPart = mvDepthPoolPart(id, rOut);
    uint256 positionBefore = _AirlockDepth.positionRedemptionOf(id);

    _AirlockDepth.removeDepth(e, id, rOut);

    assert(positionBefore - _AirlockDepth.positionRedemptionOf(id) <= poolPart + 1,
        "the position gives up only what the parked books leave to it");
}
