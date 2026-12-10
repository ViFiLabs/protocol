// A whole capacity removal's delivery per token order, at a pool liquidity under 2^96. Own file: the lighter twin.

import "MetaVifi_depth_slice_capacity_delivery.spec";

// The token-order split's two rules and reaches with the pool's liquidity and every position's liquidity in it
// under 2^96: about 2.2e9 RT, with its FT, at NGN's rate of about 1329 FT per RT.

// The pool's in range liquidity and every position's, whatever the tick spacing's full range, under 2^96.
function mvRequireALiquidityUnderTwoToThe96(bytes32 id) {
    address manager = _AirlockDepth.poolManagerOf();
    bytes32 pid = ghostPoolManagerPoolId(_AirlockDepth.vpammCurrency0Of(id), _AirlockDepth.vpammCurrency1Of(id),
        _AirlockDepth.vpammFeeOf(id), _AirlockDepth.vpammTickSpacingOf(id), _AirlockDepth.vpammHooksOf(id));
    require(ghostPoolManagerLiquidity128[manager][pid] < 2 ^ 96
        && (forall bytes32 position. ghostPoolManagerPositionLiquidity128[manager][pid][position] < 2 ^ 96),
        "SCOPE: a pool and position liquidity under 2^96, about 2.2e9 RT at NGN's rate, the lighter twin's range");
}

// --- unit_tests ---

// MV-UT-140e: with FT first and the liquidity under 2^96, a whole capacity removal raises its hub by the capacity
// less one unit.
// NOTE: The split run's FT-first rule at a liquidity under 2^96; in the pool price range where the balanced pull
// floors under one unit.
rule utMvAWholeCapacityRemovalWithFtFirstAtABoundedLiquidityRaisesItsHubByTheCapacityLessOneUnit(env e, bytes32 id) {
    require(ghostSqrtPriceAtTick(-887220) == 4306310044
        && ghostSqrtPriceAtTick(887220) == 1457652066949847389969617340386294118487833376468,
        "SAFE: the two full-range prices at TickMath's own values, which the scene leaves to a monotone ghost");
    ghostDepthTieId = id;
    require(!_AirlockDepth.isTerminated(id) && e.msg.value == 0 && mvDepthCapacityBooksHold(id),
        "SCOPE: a live currency whose books hold, as the whole capacity reach's");
    require(_AirlockDepth.ftIsCurrency0Of(id), "SCOPE: FT sorts first; the other order is the next rule's half");
    mvRequireAPoolPriceWhosePullFloorsUnderOneUnit(id);
    mvRequireALiquidityUnderTwoToThe96(id);
    uint256 capacity = _AirlockDepth.liquidCapacity(id);
    mathint hubBefore = _AirlockDepth.hubOf(id);

    _AirlockDepth.removeDepth(e, id, require_uint256(capacity * 10 ^ 12));

    assert(_AirlockDepth.hubOf(id) >= hubBefore + capacity - 1,
        "the hub gains at most one raw unit less than the capacity the view announced");
}

// MV-UT-140f: with FT second and the liquidity under 2^96, a whole capacity removal raises its hub by the capacity
// less one unit.
// NOTE: The split run's FT-second rule at a liquidity under 2^96; in the pool price range where the balanced pull
// floors under one unit.
rule utMvAWholeCapacityRemovalWithFtSecondAtABoundedLiquidityRaisesItsHubByTheCapacityLessOneUnit(env e, bytes32 id) {
    require(ghostSqrtPriceAtTick(-887220) == 4306310044
        && ghostSqrtPriceAtTick(887220) == 1457652066949847389969617340386294118487833376468,
        "SAFE: the two full-range prices at TickMath's own values, which the scene leaves to a monotone ghost");
    ghostDepthTieId = id;
    require(!_AirlockDepth.isTerminated(id) && e.msg.value == 0 && mvDepthCapacityBooksHold(id),
        "SCOPE: a live currency whose books hold, as the whole capacity reach's");
    require(!_AirlockDepth.ftIsCurrency0Of(id), "SCOPE: FT sorts second; the other order is the previous rule's half");
    mvRequireAPoolPriceWhosePullFloorsUnderOneUnit(id);
    mvRequireALiquidityUnderTwoToThe96(id);
    uint256 capacity = _AirlockDepth.liquidCapacity(id);
    mathint hubBefore = _AirlockDepth.hubOf(id);

    _AirlockDepth.removeDepth(e, id, require_uint256(capacity * 10 ^ 12));

    assert(_AirlockDepth.hubOf(id) >= hubBefore + capacity - 1,
        "the hub gains at most one raw unit less than the capacity the view announced");
}

// --- reachability ---

// MV-RC-246: with FT first and the liquidity under 2^96, a whole capacity removal can raise exactly that capacity
// for its hub.
rule rcMvAWholeCapacityRemovalWithFtFirstAtABoundedLiquidityCanRaiseExactlyThatCapacity(env e, bytes32 id) {
    require(ghostSqrtPriceAtTick(-887220) == 4306310044
        && ghostSqrtPriceAtTick(887220) == 1457652066949847389969617340386294118487833376468,
        "SAFE: the two full-range prices at TickMath's own values, which the scene leaves to a monotone ghost");
    ghostDepthTieId = id;
    require(!_AirlockDepth.isTerminated(id) && e.msg.value == 0 && mvDepthCapacityBooksHold(id),
        "SCOPE: a live currency whose books hold, as the whole capacity reach's");
    require(_AirlockDepth.ftIsCurrency0Of(id), "SCOPE: FT sorts first, the half this reach answers for");
    mvRequireAPoolPriceWhosePullFloorsUnderOneUnit(id);
    mvRequireALiquidityUnderTwoToThe96(id);
    uint256 capacity = _AirlockDepth.liquidCapacity(id);
    mathint hubBefore = _AirlockDepth.hubOf(id);

    _AirlockDepth.removeDepth(e, id, require_uint256(capacity * 10 ^ 12));

    satisfy(_AirlockDepth.hubOf(id) == hubBefore + capacity && capacity > 0,
        "the whole announced capacity reaches the hub to the unit");
}

// MV-RC-247: with FT second and the liquidity under 2^96, a whole capacity removal can raise exactly that capacity
// for its hub.
rule rcMvAWholeCapacityRemovalWithFtSecondAtABoundedLiquidityCanRaiseExactlyThatCapacity(env e, bytes32 id) {
    require(ghostSqrtPriceAtTick(-887220) == 4306310044
        && ghostSqrtPriceAtTick(887220) == 1457652066949847389969617340386294118487833376468,
        "SAFE: the two full-range prices at TickMath's own values, which the scene leaves to a monotone ghost");
    ghostDepthTieId = id;
    require(!_AirlockDepth.isTerminated(id) && e.msg.value == 0 && mvDepthCapacityBooksHold(id),
        "SCOPE: a live currency whose books hold, as the whole capacity reach's");
    require(!_AirlockDepth.ftIsCurrency0Of(id), "SCOPE: FT sorts second, the half this reach answers for");
    mvRequireAPoolPriceWhosePullFloorsUnderOneUnit(id);
    mvRequireALiquidityUnderTwoToThe96(id);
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
