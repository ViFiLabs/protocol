// The liquid capacity before and after one purchase. Own file: its first rule is expected to fail.

import "../../shared/math.spec";
import "../../shared/bitops.spec";
import "../../shared/libraries/FullMath.spec";
import "../../shared/libraries/TickMath.spec";
import "../../shared/libraries/ExitMath.spec";
import "../../shared/tokens/SplitLeg_cvl.spec";
import "../../shared/models/PoolManager_cvl.spec";
import "../../shared/models/PoolManager_removal_tie_none.spec";
import "../setup/depth/MetaVifi_depth_slice_capacity_purchase_point_definitions.spec";

// --- high_level ---

// MV-HL-260e: from one real start, a purchase lowers the liquid capacity by one unit at most.
// UNSAFE: one currency as its registration leaves it, and the results of a 1,000 USDC buy by hand; we lose other starts
rule hlMvAPurchaseNeverLowersTheLiquidCapacityFromOneStart(bytes32 id) {
    setupMvCapacityPurchasePoint(id);
    uint256 before = _AirlockCapacityPurchase.liquidCapacity(id);

    mvCapacityPurchaseMade(id);
    uint256 after = _AirlockCapacityPurchase.liquidCapacity(id);

    assert(after + 1 >= before, "a purchase never lowers the liquid capacity beyond one unit");
}

// --- reachability ---

// MV-RC-69b: a 1,000 USDC purchase can lower the liquid capacity by 79.282363 USDC.
// UNSAFE: one currency as its registration leaves it, and the results of a 1,000 USDC buy by hand; we lose other starts
rule rcMvAPurchaseCanLowerTheLiquidCapacityBySeventyNineDollars(bytes32 id) {
    setupMvCapacityPurchasePoint(id);
    uint256 before = _AirlockCapacityPurchase.liquidCapacity(id);

    mvCapacityPurchaseMade(id);
    uint256 after = _AirlockCapacityPurchase.liquidCapacity(id);

    satisfy(before == 38947368421 && after == 38868086058,
        "the capacity goes from 38,947.368421 to 38,868.086058 USDC");
}
