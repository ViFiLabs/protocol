// A removal the parked books cover leaves the pool's position. Own file: by topic only; it could join depth_slice_properties.

import "../../shared/math.spec";
import "../../shared/bitops.spec";
import "../../shared/libraries/FullMath.spec";
import "../../shared/libraries/TickMath.spec";
import "../../shared/libraries/ExitMath.spec";
import "../../shared/tokens/SplitLeg_cvl.spec";
import "../../shared/models/PoolManager_cvl.spec";
import "../../shared/models/PoolManager_removal_tie_none.spec";
import "../setup/depth/MetaVifi_depth_slice_definitions.spec";

// MV-UT-54: a depth removal the parked books cover leaves the pool's position as it was.
rule utMvRemoveDepthTheParkedBooksCoverLeavesThePool(env e, bytes32 id, uint256 rOut) {
    mathint poolPart = mvDepthPoolPart(id, rOut);
    uint256 positionBefore = _AirlockDepth.positionRedemptionOf(id);

    _AirlockDepth.removeDepth(e, id, rOut);

    assert(poolPart == 0 => _AirlockDepth.positionRedemptionOf(id) == positionBefore,
        "the pool keeps its position when the parked books pay the removal");
}
