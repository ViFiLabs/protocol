// A terminated currency's liquid capacity is zero. Own file: it runs on the capacity harness alone.

import "../../shared/math.spec";
import "../../shared/bitops.spec";
import "../../shared/libraries/FullMath.spec";
import "../../shared/libraries/TickMath.spec";
import "../../shared/libraries/ExitMath.spec";
import "../../shared/tokens/SplitLeg_cvl.spec";
import "../../shared/models/PoolManager_cvl.spec";
import "../../shared/models/PoolManager_removal_tie_none.spec";

// The depth slice over its capacity subclass, which adds the library's liquid capacity to the depth harness.
using AirlockLibDepthCapacityHarness as _AirlockDepthCapacity;

methods {
    function _AirlockDepthCapacity.liquidCapacity(bytes32) external returns (uint256) envfree;
    function _AirlockDepthCapacity.isTerminated(bytes32) external returns (bool) envfree;
}

// MV-HL-210: a terminated currency's liquid capacity is zero.
rule hlMvALiquidCapacityIsZeroOnceTerminated(bytes32 id) {
    bool terminated = _AirlockDepthCapacity.isTerminated(id);

    uint256 capacity = _AirlockDepthCapacity.liquidCapacity(id);

    assert(terminated => capacity == 0, "a closed currency offers a raise nothing to pull");
}
