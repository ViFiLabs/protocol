// The QM contraction point's exact FT input over an FT range: the input's range, the exit size held to its root
// bracket, and the answers after the door at v4's exact-out arithmetic for the leg the exit sizes.

import "VARQHook_LinkedMetaVifi_contraction_point.spec";
import "VARQHook_LinkedMetaVifi_properties_contraction_exact_output_point_definitions.spec";

// The curve reserves of the core's position at the point and its protocol rate, WAD; the pool's liquidity and its
// price before the door, the price in Q64.96.
definition XR_AT_THE_QM_POINT() returns uint256 = 49999999999999999999999;
definition YF_AT_THE_QM_POINT() returns uint256 = 3322499999999999999999992;
definition PR_AT_THE_QM_POINT() returns uint256 = 1329000000000000000000;
definition LIQUIDITY_AT_THE_QM_POINT() returns mathint = 407584347098855110093601;
definition SQRT_PRICE_AT_THE_QM_POINT() returns mathint = 645843177804368339026270910302;

// The exit's equation times (xR - t) * 1e18 at the point's pool, at t redemption tokens: negative below its exact
// smaller root, positive above it up to xR.
definition EXIT_ROOT_SIDE_AT_THE_QM_POINT(mathint t, mathint exitF) returns mathint =
    t * PR_AT_THE_QM_POINT() * (XR_AT_THE_QM_POINT() - t) + YF_AT_THE_QM_POINT() * t * 10^18
        - exitF * (XR_AT_THE_QM_POINT() - t) * 10^18;

// One exact FT input over the twins' range of 0.01 to 1,000,000 FT: one listed venue, no hook data, the PoolManager
// forwarding, a swapper outside the scene; returns the FT in.
function qmPinExactInputContractionOverTheRange(env e, address sender, Hooks.SwapParams params, bytes hookData)
    returns mathint
{
    mathint f = 0 - to_mathint(params.amountSpecified);
    require(ghostMvAycVenuesLength == 1, "SCOPE: one listed AYC venue");
    require(f >= 10^16 && f <= 10^24, "SCOPE: an exact FT input of 0.01 to 1,000,000 FT (a negative amount)");
    require(hookData.length == 0, "SCOPE: no hook data");
    require(e.msg.sender == _VARQHook.poolManager(), "SCOPE: the PoolManager forwards the swap");
    require(sender != _MetaVifi && sender != _VARQHook && sender != _HelperCVL && sender != 0,
        "SCOPE: a swapper outside the scene");
    return f;
}

// The redemption tokens the exit buys for f at the point's pool and rate: the size optimalR gives, held to the two
// sides of its exact root, then cut to whole dollars one wei under it, as VARQLib's exit cuts it before the swap.
function qmExitSizeAtThePoint(mathint f) returns mathint {
    mathint x = ghostOptimalR(require_uint256(f), XR_AT_THE_QM_POINT(), YF_AT_THE_QM_POINT(), PR_AT_THE_QM_POINT());
    require(EXIT_ROOT_SIDE_AT_THE_QM_POINT(x - 1, f) < 0,
        "UNSAFE: the exit sizes under one wei past its exact root (MV-HL-82, undecided on the MetaVifi scene)");
    require(EXIT_ROOT_SIDE_AT_THE_QM_POINT(x + 2, f) >= 0,
        "UNSAFE: the exit sizes under two wei short of its exact root (MV-HL-80, undecided on the MetaVifi scene)");
    return ((x - 1) / 10^12) * 10^12;
}

// The answers after the door of f FT in buying x, but the two USDC conjuncts a payout fault would move: the RT leg
// the code checks; price, charge and tick at v4's exact-out arithmetic; the rest as at the point.
function qmContractionAnswersOverTheRangeButTheUsdc(env e, mathint f, mathint x) {
    address pm = _MetaVifi.poolManager();
    address ft = ghostMvOneCurrencyFt;
    address rt = ghostMvOneCurrencyRt;
    address ssHook = ghostMvOneCurrencySsammKeyHooks;
    bytes32 pid = ghostPoolManagerPoolId(ghostMvOneCurrencyVpammKeyCurrency0, ghostMvOneCurrencyVpammKeyCurrency1,
        require_uint24(ghostMvOneCurrencyVpammKeyFee24), require_int24(ghostMvOneCurrencyVpammKeyTickSpacing24),
        ghostMvOneCurrencyVpammKeyHooks);
    mathint liq = LIQUIDITY_AT_THE_QM_POINT();
    mathint p0 = SQRT_PRICE_AT_THE_QM_POINT();
    mathint p1 = ghostPoolManagerSqrtPriceX96[pm][pid];
    mathint charged = ghostERC20Balances128[ft][pm] - 3322500000000000000000000 + f;
    int24 t1 = require_int24(ghostPoolManagerTick[pm][pid]);
    require(ghostSqrtPriceAtTick(-887220) == 4306310044
        && ghostSqrtPriceAtTick(887220) == 1457652066949847389969617340386294118487833376468,
        "SCOPE: the TickMath summary's prices at the full range's two ticks, v4's own");
    require(ghostPoolManagerUnlocked[pm] && ghostPoolManagerLpFee24[pm][pid] == 0,
        "SCOPE: the PoolManager's lock open, as the door requires, and the pool's fee its key's zero");
    require(ghostPoolManagerLiquidity128[pm][pid] == 407584347098855110093601,
        "TRUSTED: a swap leaves the pool's liquidity at the core's full-range position's");
    require(ghostERC20Balances128[rt][pm] == 50000000000000000000000 - x,
        "SCOPE: the swap delivers exactly the exit's size, which the code checks before it settles");
    require(p1 * (liq * 2^96 - x * p0) >= liq * 2^96 * p0 && (p1 - 1) * (liq * 2^96 - x * p0) < liq * 2^96 * p0,
        "TRUSTED: the price after at v4's exact-out step for that leg, rounded up");
    require(charged * 2^96 >= liq * (p1 - p0) && (charged - 1) * 2^96 < liq * (p1 - p0),
        "TRUSTED: the FT charged at v4's exact-out input for that price, rounded up");
    require(to_mathint(ghostSqrtPriceAtTick(t1)) <= p1
        && p1 < to_mathint(ghostSqrtPriceAtTick(require_int24(t1 + 1))),
        "TRUSTED: the tick after the price's own, as v4 sets it");
    require(ghostERC20Balances128[ft][_MetaVifi] == ghostMvOneCurrencyZF256
        && ghostERC20Balances128[rt][_MetaVifi] == ghostMvOneCurrencyZR256,
        "SCOPE: the core holds its parked books");
    require(ghostERC20Balances128[ft][_VARQHook] == 0, "SCOPE: the hook keeps none of the FT it passes on");
    require(ghostMvOneCurrencySsammKeyCurrency0 == ft
        && ghostSsCvlReserve0128[ssHook] == 13290000000000000000000000 && ghostSsCvlWadScale064[ssHook] == 1
        && ghostSsCvlReserve1128[ssHook] == 13290000000000 && ghostSsCvlWadScale164[ssHook] == 1000000000000
        && ghostSsCvlTotalShares256[ssHook] == 26580000000000000000000000,
        "SCOPE: the ssAMM at the Issuer's genesis seed, the FT sorted first: W_F and its cNGN leg at par");
    env eG;
    uint256 seedD = readDSsAMMMathCVL(13290000000000000000000000, 13290000000000000000000000,
        require_uint256(ghostSsCvlAmplification256[ssHook]));
    require(ghostMvOneThetaMinOf256 == 100000000000000000
        && _MetaVifi.genesisDOfView(eG, ghostMvCurrencyIdOne) == seedD,
        "SCOPE: the naira's theta floor of 0.1 over the seed's D");
}
