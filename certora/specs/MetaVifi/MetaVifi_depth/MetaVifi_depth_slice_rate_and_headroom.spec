// The depth removal rule whose two halves run in two files. Own file: the rate half and the headroom half share it.

import "../../shared/math.spec";
import "../../shared/bitops.spec";
import "../../shared/libraries/FullMath.spec";
import "../../shared/libraries/TickMath.spec";
import "../../shared/libraries/ExitMath.spec";
import "../../shared/tokens/SplitLeg_cvl.spec";
import "../../shared/models/PoolManager_cvl.spec";
import "../../shared/models/PoolManager_removal_tie_none.spec";
import "../setup/depth/MetaVifi_depth_slice_rate_and_headroom_definitions.spec";

// --- unit_tests ---

// MV-UT-35: a depth removal lowers neither the protocol rate nor the headroom, which rises one unit at most.
rule utMvRemoveDepthKeepsTheRateAndTheHeadroom(env e, bytes32 id, uint256 rOut) {
    address ft = _AirlockDepthEscrow.fiatTokenOf(id);
    address rt = _AirlockDepthEscrow.redemptionTokenOf(id);
    require(ft != rt,
        "TRUSTED: the factory makes both legs fresh, apart from each other (ViFiFactory.createCurrency)");
    mathint fiatBefore = ghostERC20TotalSupply256[ft];
    mathint redemptionBefore = ghostERC20TotalSupply256[rt];
    mathint headroomBefore = mvDepthHeadroom(id);

    _AirlockDepthEscrow.removeDepth(e, id, rOut);

    mathint fiatAfter = ghostERC20TotalSupply256[ft];
    mathint redemptionAfter = ghostERC20TotalSupply256[rt];
    mathint headroomAfter = mvDepthHeadroom(id);

    assert(fiatAfter * redemptionBefore >= fiatBefore * redemptionAfter,
        "a depth removal never lowers the protocol rate");
    assert(headroomBefore <= headroomAfter && headroomAfter <= headroomBefore + 1,
        "a depth removal leaves the headroom as it was or one unit higher");
}
