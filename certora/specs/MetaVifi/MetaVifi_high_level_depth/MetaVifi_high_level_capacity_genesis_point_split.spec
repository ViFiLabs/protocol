// The genesis point's capacity at its two pinned reads, and the pair's claim at them. Own file: that mulDiv bracket.

import "MetaVifi_high_level_capacity_genesis_point.spec";

// The genesis point's capacity pair split into its two reads, each pinned to its value in exact integers, and the
// pair's claim at those two values; mulDiv bracketed by its two products, so no mulDiv on the capacity's path divides.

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

// MV-UT-151b: a lower pool price never lowers the capacity beyond one unit at the genesis point's pinned reads.
// NOTE: The genesis legs' books, the price moved to v4's next after one RT sold; each read at its proved value.
rule utMvALowerPoolPriceNeverLowersTheCapacityAtTheGenesisPointsPinnedReads(env e, bytes32 id) {
    setupMetaVifiValidState(e);
    require(id == ghostMvCurrencyIdOne, "SAFE: binds the currency the one-currency books mirror");
    mvPinRegistrationPointLiveRate(e);
    require(ghostSqrtPriceAtTick(-887220) == 4306310044
        && ghostSqrtPriceAtTick(887220) == 1457652066949847389969617340386294118487833376468,
        "SAFE: TickMath's own full-range prices, a ghost here");
    mvDepthNavPointPinTheBooks();
    require(ghostMvOneCurrencyZR256 == 0, "UNSAFE: no RT parked, the position holds the whole supply");
    require(ghostOptimalR(13954500000000000000022161, 49999999999999999977846, 3322499999999999999977839,
        1329000000000000000000) == 9884033678782713277022, "PROVED: exitMathSizesTheGenesisPointExitAtRest");
    require(ghostOptimalR(13954566448671026579490572, 50000999999999999977846, 3322433551328973420509428,
        1329000000000000000000) == 9884105752808818646872, "PROVED: exitMathSizesTheGenesisPointExitOneRtSold");
    address pm = _MetaVifi.poolManager();
    bytes32 pid = ghostPoolManagerPoolId(ghostMvOneCurrencyVpammKeyCurrency0, ghostMvOneCurrencyVpammKeyCurrency1,
        require_uint24(ghostMvOneCurrencyVpammKeyFee24), require_int24(ghostMvOneCurrencyVpammKeyTickSpacing24),
        ghostMvOneCurrencyVpammKeyHooks);
    uint256 before = _MetaVifi.liquidCapacity(e, id);
    require(before == 38947368421, "PROVED: utMvTheGenesisPointsCapacityAtRest");

    ghostPoolManagerSqrtPriceX96[pm][pid] = SQRT_PRICE_AFTER_ONE_RT_SOLD();
    uint256 after = _MetaVifi.liquidCapacity(e, id);
    require(after == 38947286429, "PROVED: utMvTheGenesisPointsCapacityOneRtSold");

    assert(after + 1 >= before, "a lower pool price never lowers the capacity beyond one unit");
}

// MV-UT-151c: the genesis point's capacity at rest is 38,947.368421 USDC.
// NOTE: The genesis legs' books at the registration's price.
rule utMvTheGenesisPointsCapacityAtRest(env e, bytes32 id) {
    setupMetaVifiValidState(e);
    require(id == ghostMvCurrencyIdOne, "SAFE: binds the currency the one-currency books mirror");
    mvPinRegistrationPointLiveRate(e);
    require(ghostSqrtPriceAtTick(-887220) == 4306310044
        && ghostSqrtPriceAtTick(887220) == 1457652066949847389969617340386294118487833376468,
        "SAFE: TickMath's own full-range prices, a ghost here");
    mvDepthNavPointPinTheBooks();
    require(ghostMvOneCurrencyZR256 == 0, "UNSAFE: no RT parked, the position holds the whole supply");
    require(ghostOptimalR(13954500000000000000022161, 49999999999999999977846, 3322499999999999999977839,
        1329000000000000000000) == 9884033678782713277022, "PROVED: exitMathSizesTheGenesisPointExitAtRest");
    require(ghostOptimalR(13954566448671026579490572, 50000999999999999977846, 3322433551328973420509428,
        1329000000000000000000) == 9884105752808818646872, "PROVED: exitMathSizesTheGenesisPointExitOneRtSold");
    uint256 before = _MetaVifi.liquidCapacity(e, id);

    assert(before == 38947368421, "the genesis point's capacity at rest is 38,947.368421 USDC");
}

// MV-UT-151d: the genesis point's capacity one RT sold is 38,947.286429 USDC.
// NOTE: The genesis legs' books, the price moved to v4's next after one RT sold.
rule utMvTheGenesisPointsCapacityOneRtSold(env e, bytes32 id) {
    setupMetaVifiValidState(e);
    require(id == ghostMvCurrencyIdOne, "SAFE: binds the currency the one-currency books mirror");
    mvPinRegistrationPointLiveRate(e);
    require(ghostSqrtPriceAtTick(-887220) == 4306310044
        && ghostSqrtPriceAtTick(887220) == 1457652066949847389969617340386294118487833376468,
        "SAFE: TickMath's own full-range prices, a ghost here");
    mvDepthNavPointPinTheBooks();
    require(ghostMvOneCurrencyZR256 == 0, "UNSAFE: no RT parked, the position holds the whole supply");
    require(ghostOptimalR(13954500000000000000022161, 49999999999999999977846, 3322499999999999999977839,
        1329000000000000000000) == 9884033678782713277022, "PROVED: exitMathSizesTheGenesisPointExitAtRest");
    require(ghostOptimalR(13954566448671026579490572, 50000999999999999977846, 3322433551328973420509428,
        1329000000000000000000) == 9884105752808818646872, "PROVED: exitMathSizesTheGenesisPointExitOneRtSold");
    address pm = _MetaVifi.poolManager();
    bytes32 pid = ghostPoolManagerPoolId(ghostMvOneCurrencyVpammKeyCurrency0, ghostMvOneCurrencyVpammKeyCurrency1,
        require_uint24(ghostMvOneCurrencyVpammKeyFee24), require_int24(ghostMvOneCurrencyVpammKeyTickSpacing24),
        ghostMvOneCurrencyVpammKeyHooks);

    ghostPoolManagerSqrtPriceX96[pm][pid] = SQRT_PRICE_AFTER_ONE_RT_SOLD();
    uint256 after = _MetaVifi.liquidCapacity(e, id);

    assert(after == 38947286429, "the genesis point's capacity one RT sold is 38,947.286429 USDC");
}
