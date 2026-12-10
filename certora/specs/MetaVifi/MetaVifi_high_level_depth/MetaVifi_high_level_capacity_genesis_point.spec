import "../MetaVifi_high_level/MetaVifi_high_level.spec";
import "../setup/currency/MetaVifi_registration_point_live_rate.spec";
import "../setup/depth/MetaVifi_high_level_depth_nav_point_pins.spec";
import "../setup/currency/MetaVifi_high_level_expansion_nav_point_pins.spec";

// MV-UT-151a: at the genesis point a lower pool price never lowers a live currency's capacity beyond one unit.
// NOTE: The genesis legs' books, the price moved to v4's next after one RT sold.
rule utMvALowerPoolPriceNeverLowersTheCapacityAtTheGenesisPoint(env e, bytes32 id) {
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

    ghostPoolManagerSqrtPriceX96[pm][pid] = SQRT_PRICE_AFTER_ONE_RT_SOLD();
    uint256 after = _MetaVifi.liquidCapacity(e, id);

    assert(after + 1 >= before, "a lower pool price never lowers the capacity beyond one unit");
}

// MV-RC-69a: at the genesis point a lower pool price can lower a live currency's capacity past one unit.
// NOTE: The genesis legs' books, the price moved to v4's next after one RT sold.
rule rcMvALowerPoolPriceCanLowerTheCapacityAtTheGenesisPoint(env e, bytes32 id) {
    setupMetaVifiValidState(e);
    require(id == ghostMvCurrencyIdOne, "SCOPE: binds the currency the one-currency books mirror");
    mvPinRegistrationPointLiveRate(e);
    require(ghostSqrtPriceAtTick(-887220) == 4306310044
        && ghostSqrtPriceAtTick(887220) == 1457652066949847389969617340386294118487833376468,
        "SCOPE: TickMath's own full-range prices, a ghost here");
    mvDepthNavPointPinTheBooks();
    require(ghostMvOneCurrencyZR256 == 0, "SCOPE: no RT parked, the position holds the whole supply");
    require(ghostOptimalR(13954500000000000000022161, 49999999999999999977846, 3322499999999999999977839,
        1329000000000000000000) == 9884033678782713277022, "PROVED: exitMathSizesTheGenesisPointExitAtRest");
    require(ghostOptimalR(13954566448671026579490572, 50000999999999999977846, 3322433551328973420509428,
        1329000000000000000000) == 9884105752808818646872, "PROVED: exitMathSizesTheGenesisPointExitOneRtSold");
    address pm = _MetaVifi.poolManager();
    bytes32 pid = ghostPoolManagerPoolId(ghostMvOneCurrencyVpammKeyCurrency0, ghostMvOneCurrencyVpammKeyCurrency1,
        require_uint24(ghostMvOneCurrencyVpammKeyFee24), require_int24(ghostMvOneCurrencyVpammKeyTickSpacing24),
        ghostMvOneCurrencyVpammKeyHooks);
    uint256 before = _MetaVifi.liquidCapacity(e, id);

    ghostPoolManagerSqrtPriceX96[pm][pid] = SQRT_PRICE_AFTER_ONE_RT_SOLD();
    uint256 after = _MetaVifi.liquidCapacity(e, id);

    satisfy(after + 1 < before, "a lower pool price can lower the capacity past one unit");
}
