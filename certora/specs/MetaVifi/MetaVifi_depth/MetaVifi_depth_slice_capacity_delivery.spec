// A whole capacity removal can deliver that capacity to the hub. Own file: the hub harness, in the range where the pull floors.

import "MetaVifi_depth_slice_capacity_removal.spec";
import "../setup/depth/MetaVifi_depth_slice_capacity_delivery_definitions.spec";

// The capacity view's promise to the hub, in the pool price range where the removal's pull floors under one unit.

// --- high_level ---

// MV-HL-250a: at an in-range price, a whole removal leaves its hub at most one unit short.
// NOTE: At the configs' vpAMM tick spacing of 60, in the pool price range where the balanced pull floors under 10^12
// redemption-token wei; past it the pull's floor grows with the price.
rule hlMvAWholeCapacityRemovalRaisesItsHubByTheCapacityLessOneUnit(env e, bytes32 id) {
    require(ghostSqrtPriceAtTick(-887220) == 4306310044
        && ghostSqrtPriceAtTick(887220) == 1457652066949847389969617340386294118487833376468,
        "SAFE: the two full-range prices at TickMath's own values, which the scene leaves to a monotone ghost");
    ghostDepthTieId = id;
    require(!_AirlockDepth.isTerminated(id) && e.msg.value == 0 && mvDepthCapacityBooksHold(id),
        "SCOPE: a live currency whose books hold, as the whole capacity reach's");
    mvRequireTheCurrencysOwnVpammKey(id);
    mvRequireAPoolPriceWhosePullFloorsUnderOneUnit(id);
    uint256 capacity = _AirlockDepth.liquidCapacity(id);
    mathint hubBefore = _AirlockDepth.hubOf(id);

    _AirlockDepth.removeDepth(e, id, require_uint256(capacity * 10 ^ 12));

    assert(_AirlockDepth.hubOf(id) >= hubBefore + capacity - 1,
        "the hub gains at most one raw unit less than the capacity the view announced");
}

// --- reachability ---

// MV-RC-110: removing a currency's whole liquid capacity can give its hub exactly that capacity.
// NOTE: At the configs' vpAMM tick spacing of 60.
// NOTE: The example's start is not real: the PoolManager is the zero address. The code cannot hold it.
// NOTE: Its parked tokens cover the whole capacity. A removal that also pulls from the pool can land one unit short.
rule rcMvAWholeCapacityRemovalCanRaiseExactlyThatCapacityForItsHub(env e, bytes32 id) {
    require(ghostSqrtPriceAtTick(-887220) == 4306310044
        && ghostSqrtPriceAtTick(887220) == 1457652066949847389969617340386294118487833376468,
        "SAFE: the two full-range prices at TickMath's own values, which the scene leaves to a monotone ghost");
    ghostDepthTieId = id;
    require(!_AirlockDepth.isTerminated(id) && e.msg.value == 0 && mvDepthCapacityBooksHold(id),
        "SCOPE: a live currency whose books hold, as the whole capacity reach's");
    mvRequireTheCurrencysOwnVpammKey(id);
    mvRequireTheCurrencysVpammPoolPaysNoFee(id);
    mvRequireAPoolPriceWhosePullFloorsUnderOneUnit(id);
    uint256 capacity = _AirlockDepth.liquidCapacity(id);
    mathint hubBefore = _AirlockDepth.hubOf(id);

    _AirlockDepth.removeDepth(e, id, require_uint256(capacity * 10 ^ 12));

    satisfy(_AirlockDepth.hubOf(id) == hubBefore + capacity && capacity > 0,
        "the whole announced capacity reaches the hub to the unit");
}
