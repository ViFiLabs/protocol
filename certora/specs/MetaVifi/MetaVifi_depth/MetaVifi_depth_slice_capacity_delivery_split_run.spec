// A whole capacity removal's delivery, a rule and a reach per token order. Own file: the run split by token order.

import "MetaVifi_depth_slice_capacity_delivery.spec";

// --- high_level ---

// MV-HL-250b: FT first, in-range price: a whole removal leaves its hub at most one unit short.
// NOTE: At the configs' vpAMM tick spacing of 60, in the pool price range where the balanced pull floors under 10^12
// redemption-token wei; past it the pull's floor grows with the price.
rule hlMvAWholeCapacityRemovalWithFtFirstRaisesItsHubByTheCapacityLessOneUnit(env e, bytes32 id) {
    require(ghostSqrtPriceAtTick(-887220) == 4306310044
        && ghostSqrtPriceAtTick(887220) == 1457652066949847389969617340386294118487833376468,
        "SAFE: the two full-range prices at TickMath's own values, which the scene leaves to a monotone ghost");
    ghostDepthTieId = id;
    require(!_AirlockDepth.isTerminated(id) && e.msg.value == 0 && mvDepthCapacityBooksHold(id),
        "SCOPE: a live currency whose books hold, as the whole capacity reach's");
    require(_AirlockDepth.ftIsCurrency0Of(id), "SAFE: FT sorts first, the token order the title names");
    mvRequireTheCurrencysOwnVpammKey(id);
    mvRequireAPoolPriceWhosePullFloorsUnderOneUnit(id);
    uint256 capacity = _AirlockDepth.liquidCapacity(id);
    mathint hubBefore = _AirlockDepth.hubOf(id);

    _AirlockDepth.removeDepth(e, id, require_uint256(capacity * 10 ^ 12));

    assert(_AirlockDepth.hubOf(id) >= hubBefore + capacity - 1,
        "the hub gains at most one raw unit less than the capacity the view announced");
}

// MV-HL-250c: FT second, in-range price: a whole removal leaves its hub at most one unit short.
// NOTE: At the configs' vpAMM tick spacing of 60, in the pool price range where the balanced pull floors under 10^12
// redemption-token wei; past it the pull's floor grows with the price.
rule hlMvAWholeCapacityRemovalWithFtSecondRaisesItsHubByTheCapacityLessOneUnit(env e, bytes32 id) {
    require(ghostSqrtPriceAtTick(-887220) == 4306310044
        && ghostSqrtPriceAtTick(887220) == 1457652066949847389969617340386294118487833376468,
        "SAFE: the two full-range prices at TickMath's own values, which the scene leaves to a monotone ghost");
    ghostDepthTieId = id;
    require(!_AirlockDepth.isTerminated(id) && e.msg.value == 0 && mvDepthCapacityBooksHold(id),
        "SCOPE: a live currency whose books hold, as the whole capacity reach's");
    require(!_AirlockDepth.ftIsCurrency0Of(id), "SAFE: FT sorts second, the token order the title names");
    mvRequireTheCurrencysOwnVpammKey(id);
    mvRequireAPoolPriceWhosePullFloorsUnderOneUnit(id);
    uint256 capacity = _AirlockDepth.liquidCapacity(id);
    mathint hubBefore = _AirlockDepth.hubOf(id);

    _AirlockDepth.removeDepth(e, id, require_uint256(capacity * 10 ^ 12));

    assert(_AirlockDepth.hubOf(id) >= hubBefore + capacity - 1,
        "the hub gains at most one raw unit less than the capacity the view announced");
}

// --- reachability ---

// MV-RC-224: with FT first, removing the whole capacity can give the hub exactly that capacity.
// NOTE: At the configs' vpAMM tick spacing of 60.
// NOTE: The example's start is not real: the pool price is 0 and the RT is the PoolManager. The code cannot hold it.
// NOTE: Its parked tokens cover the whole capacity. A removal that also pulls from the pool can land one unit short.
rule rcMvAWholeCapacityRemovalWithFtFirstCanRaiseExactlyThatCapacityForItsHub(env e, bytes32 id) {
    require(ghostSqrtPriceAtTick(-887220) == 4306310044
        && ghostSqrtPriceAtTick(887220) == 1457652066949847389969617340386294118487833376468,
        "SAFE: the two full-range prices at TickMath's own values, which the scene leaves to a monotone ghost");
    ghostDepthTieId = id;
    require(!_AirlockDepth.isTerminated(id) && e.msg.value == 0 && mvDepthCapacityBooksHold(id),
        "SCOPE: a live currency whose books hold, as the whole capacity reach's");
    require(_AirlockDepth.ftIsCurrency0Of(id), "SCOPE: FT sorts first, the half this reach answers for");
    mvRequireTheCurrencysOwnVpammKey(id);
    mvRequireTheCurrencysVpammPoolPaysNoFee(id);
    mvRequireAPoolPriceWhosePullFloorsUnderOneUnit(id);
    uint256 capacity = _AirlockDepth.liquidCapacity(id);
    mathint hubBefore = _AirlockDepth.hubOf(id);

    _AirlockDepth.removeDepth(e, id, require_uint256(capacity * 10 ^ 12));

    satisfy(_AirlockDepth.hubOf(id) == hubBefore + capacity && capacity > 0,
        "the whole announced capacity reaches the hub to the unit");
}

// MV-RC-225: with FT second, removing the whole capacity can give the hub exactly that capacity.
// NOTE: At the configs' vpAMM tick spacing of 60.
// NOTE: The example's start is not real: the FT is the core itself and the hub is 2^256 - 2. The code cannot hold it.
// NOTE: Its parked tokens cover the whole capacity. A removal that also pulls from the pool can land one unit short.
rule rcMvAWholeCapacityRemovalWithFtSecondCanRaiseExactlyThatCapacityForItsHub(env e, bytes32 id) {
    require(ghostSqrtPriceAtTick(-887220) == 4306310044
        && ghostSqrtPriceAtTick(887220) == 1457652066949847389969617340386294118487833376468,
        "SAFE: the two full-range prices at TickMath's own values, which the scene leaves to a monotone ghost");
    ghostDepthTieId = id;
    require(!_AirlockDepth.isTerminated(id) && e.msg.value == 0 && mvDepthCapacityBooksHold(id),
        "SCOPE: a live currency whose books hold, as the whole capacity reach's");
    require(!_AirlockDepth.ftIsCurrency0Of(id), "SCOPE: FT sorts second, the half this reach answers for");
    mvRequireTheCurrencysOwnVpammKey(id);
    mvRequireTheCurrencysVpammPoolPaysNoFee(id);
    mvRequireAPoolPriceWhosePullFloorsUnderOneUnit(id);
    uint256 capacity = _AirlockDepth.liquidCapacity(id);
    mathint hubBefore = _AirlockDepth.hubOf(id);

    _AirlockDepth.removeDepth(e, id, require_uint256(capacity * 10 ^ 12));

    satisfy(_AirlockDepth.hubOf(id) == hubBefore + capacity && capacity > 0,
        "the whole announced capacity reaches the hub to the unit");
}

// PROVER: the same integer as the floor's mulDivRoundingCVL, bracketed by products instead of / and %
override function mulDivRoundingCVL(mathint numerator, mathint multiplier, mathint denominator, bool roundingUp)
    returns uint256
{
    ghostMathHits = ghostMathHits + 1;
    if (denominator == 0) {
        revert("mulDiv divides by zero");
    }
    mathint product = numerator * multiplier;
    // the quotient past 256 bits reverts, as the library does
    if (roundingUp ? product > max_uint256 * denominator : product >= (max_uint256 + 1) * denominator) {
        revert("mulDiv overflows 256 bits");
    }
    uint256 result;
    require(roundingUp
        ? (result * denominator >= product && (result - 1) * denominator < product)
        : (result * denominator <= product && (result + 1) * denominator > product),
        "SAFE: binds the quotient, the one integer the two products bracket");
    return result;
}
