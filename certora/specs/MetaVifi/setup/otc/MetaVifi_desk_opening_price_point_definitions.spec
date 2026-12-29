// The point of the desk's fill at the block's opening price: its starting state, two cuts and the pool's curve.

import "../../MetaVifi_state/MetaVifi_valid_state.spec";
import "../core/MetaVifi_solo.spec";
import "../core/MetaVifi_cw3.spec";
import "../core/MetaVifi_baseline_cuts.spec";

methods {
    // SAFE: whether a newer print waits at the gate is a free answer per gate and currency (OracleGate.isPending)
    function _.isPending(bytes32 currencyId) external
        => ghostMvDeskPointPrintPending[calledContract][currencyId] expect bool UNRESOLVED;

    // SAFE: the exit root feeds only the desk's NAV cap, which the next entry answers
    function ExitMath.tryOptimalR(uint256, uint256, uint256, uint256) internal returns (bool, uint256) => NONDET;

    // UNSAFE: the desk's NAV cap never clips the fill; a clipped fill is not checked
    function OtcLib._clipForward(OtcLib.Standing memory, uint256, uint256, uint256 asked) internal
        returns (uint256) => mvDeskPointWholeFillCVL(asked);
}

// Whether a newer accepted print waits at a gate for a currency.
persistent ghost mapping(address => mapping(bytes32 => bool)) ghostMvDeskPointPrintPending;

function mvDeskPointWholeFillCVL(uint256 asked) returns uint256 {
    return asked;
}

// The FT one USDC exact in gives the caller at the point with the desk shut, and what that expansion's swap does: the
// RT it sells and the FT the pool gives for it.
definition MV_DESK_POINT_FT_ALONE() returns mathint = 1392592981520442598285;
definition MV_DESK_POINT_RT_SOLD_ALONE() returns mathint = 998000000000000000;
definition MV_DESK_POINT_SWAP_FT_ALONE() returns mathint = 66250981520442598286;

// The pool's two legs as the call begins.
definition MV_DESK_POINT_POOL_RT() returns mathint = 1000000000000000000000;
definition MV_DESK_POINT_POOL_FT() returns mathint = 66450000000000000000000;

// One live currency, one USDC exact in, the config's 20 bps fee and genesis fields, a rate one unit under the config's,
// a thousand FT parked and no hub; the desk's price is the caller's own.
function mvDeskPointCore(env e, bytes32 id, int256 amount, uint256 deskPrice) {
    require(ghostMvCurrencyIdsLength == 1 && !ghostMvOneCurrencyTerminated && id == ghostMvCurrencyIdOne,
        "UNSAFE: the one live currency");
    require(amount == -1000000, "SCOPE: one USDC exact in (a negative amount is exact in)");
    require(ghostMvOneCurrencyGamma256 == 2000000000000000 && ghostMvOneCurrencyAlphaBps256 == 10000,
        "UNSAFE: only the client's 20 bps swap fee is checked, all of it to the vault");
    require(ghostMvOneCurrencyQU256 == 0 && ghostMvOneCurrencyBU256 == 0,
        "SCOPE: no fee or rent booked yet, as registration leaves them");
    // (config: config/ngn.config.toml currency.genesis.provision, currency.genesis.buffer, currency.8453.premium,
    // zk_oracle.genesis_rate)
    require(ghostMvOneCurrencyProvision256 == 100000000000 && ghostMvOneCurrencyBuffer256 == 500000000000000000
        && ghostMvOneCurrencyPremium256 == 66450000000000000000
        && ghostMvOneCurrencyGenesisOr256 == 1329000000000000000000,
        "SCOPE: the genesis fields of the deployment's config (config/ngn.config.toml)");
    // (config: config/ngn.config.toml -, -, zk_oracle.tau_stale, -)
    require(ghostOgCvlRate256[ghostMvOneCurrencyRateSource][ghostMvCurrencyIdOne] == 1328999999999999999999
        && ghostOgCvlAcceptedAt64[ghostMvOneCurrencyRateSource][ghostMvCurrencyIdOne] == 1794614400
        && ghostOgCvlTauStale64[ghostMvOneCurrencyRateSource][ghostMvCurrencyIdOne] == 259200
        && e.block.timestamp == 1794614401,
        "SCOPE: a rate one unit under the config's, accepted one second before the call");
    require(ghostMvOneCurrencyZF256 == 1000000000000000000000 && ghostMvOneCurrencyHU256 == 0
        && ghostMvOneCurrencySU256 == 100000000000,
        "SCOPE: a thousand FT parked, no hub, the whole provision in escrow");
    require(ghostERC20TotalSupply256[ghostMvOneCurrencyFt] == 1329000000000000000000000
        && ghostERC20TotalSupply256[ghostMvOneCurrencyRt] == 1000000000000000000000,
        "SCOPE: the two supplies, a protocol rate of 1329 FT per RT");
    require(ghostMvPausedUntil256 == 0 && ghostMvPausedUntilOfZero256 == 0 && ghostMvOnePausedUntilOf256 == 0,
        "SCOPE: no pause ever set");
    require(ghostMvOneOtcPremiumLimit128 == to_mathint(deskPrice) && ghostMvOneOtcFloorZF128 == 10000000000000
        && ghostMvOneOtcFloorZR128 == 0,
        "SCOPE: the desk's posted price, its FT floor at 1e-5 of the genesis parked FT");
}

// The pool, the holders, the ssAMM and the theta clock, scaled to the supplies.
function mvDeskPointPool(env e, address recipient, bytes data) {
    address pm = _MetaVifi.poolManager();
    address usdc = _MetaVifi.usdc();
    address ft = ghostMvOneCurrencyFt;
    address rt = ghostMvOneCurrencyRt;
    address ssHook = ghostMvOneCurrencySsammKeyHooks;
    // (config: config/ngn.config.toml currency.vpamm.fee, currency.vpamm.tick_spacing)
    require(ghostMvOneCurrencyVpammKeyCurrency0 == rt && ghostMvOneCurrencyVpammKeyCurrency1 == ft
        && !ghostMvOneCurrencyFtIsCurrency0 && ghostMvOneCurrencyVpammKeyFee24 == 0
        && ghostMvOneCurrencyVpammKeyTickSpacing24 == 60
        && to_mathint(ghostMvOneCurrencyVpammKeyHooks) % 16 == 8,
        "SCOPE: the vpAMM key at the config's spacing, FT as currency1, no fee, a hook returning the before swap delta");
    bytes32 pid = ghostPoolManagerPoolId(ghostMvOneCurrencyVpammKeyCurrency0, ghostMvOneCurrencyVpammKeyCurrency1,
        require_uint24(ghostMvOneCurrencyVpammKeyFee24), require_int24(ghostMvOneCurrencyVpammKeyTickSpacing24),
        ghostMvOneCurrencyVpammKeyHooks);
    bytes32 position = ghostPoolManagerPositionKey(_MetaVifi, -887220, 887220, to_bytes32(0));
    require(ghostSqrtPriceAtTick(-887220) == 4306310044
        && ghostSqrtPriceAtTick(887220) == 1457652066949847389969617340386294118487833376468,
        "SCOPE: the TickMath summary's prices at the full range's two ticks, v4's own");
    require(ghostPoolManagerSqrtPriceX96[pm][pid] == 645843177804368339026270910302
        && ghostPoolManagerTick[pm][pid] == 41966 && ghostPoolManagerLiquidity128[pm][pid] == 8151686941977102201872
        && ghostPoolManagerPositionLiquidity128[pm][pid][position] == 8151686941977102201872,
        "SCOPE: the core's full-range position at the premium, the pool's only liquidity");
    require(ghostPoolManagerCurrencyDelta[pm][_MetaVifi][ft] == 0
        && ghostPoolManagerCurrencyDelta[pm][_MetaVifi][rt] == 0,
        "SCOPE: the core owes the PoolManager nothing and is owed nothing, as every earlier call leaves it");
    require(ghostMvOneCurrencyXR256 == 1000000000000000000000 && ghostMvOneCurrencyZR256 == 0,
        "SCOPE: every redemption token pooled, none parked");
    require(MV_HELD_ONLY_BY(rt, _MetaVifi, pm) && ghostERC20Balances128[rt][pm] == MV_DESK_POINT_POOL_RT()
        && ghostERC20Balances128[ft][pm] == MV_DESK_POINT_POOL_FT(),
        "SCOPE: the PoolManager holds the position's two legs, and no holder but it and the core holds RT");
    require(ghostERC20Balances128[ft][_MetaVifi] == 1000000000000000000000
        && ghostERC20Balances128[usdc][_MetaVifi] == 100000000000,
        "SCOPE: the core holds its parked FT and its currency's escrow");
    require(e.msg.sender != _MetaVifi && e.msg.sender != pm && ghostERC20Balances128[usdc][e.msg.sender] == 1000000,
        "SCOPE: a payer outside the core and the PoolManager, holding the one USDC it owes");
    require(recipient != _MetaVifi && recipient != pm && recipient != 0 && ghostERC20Balances128[ft][recipient] == 0,
        "SCOPE: a recipient outside the core and the PoolManager, holding no FT");
    require(data.length == 0, "UNSAFE: no callback data");
    require(ghostMvOneCurrencySsammKeyCurrency0 == ft
        && ghostSsCvlReserve0128[ssHook] == 132900000000000000000000 && ghostSsCvlWadScale064[ssHook] == 1
        && ghostSsCvlReserve1128[ssHook] == 132900000000 && ghostSsCvlWadScale164[ssHook] == 1000000000000
        && ghostSsCvlTotalShares256[ssHook] == 265800000000000000000000,
        "SCOPE: the ssAMM seeded at par with a tenth of the FT supply in each leg, the FT sorted first");
    env eG;
    uint256 seedD = readDSsAMMMathCVL(132900000000000000000000, 132900000000000000000000,
        require_uint256(ghostSsCvlAmplification256[ssHook]));
    // (config: config/ngn.config.toml currency.theta_min)
    require(ghostMvOneThetaMinOf256 == 100000000000000000
        && _MetaVifi.genesisDOf(eG, ghostMvCurrencyIdOne) == seedD,
        "SCOPE: the naira's theta floor of 0.1 over the seed's D");
    require(!ghostMvOneThetaClockBelow && ghostMvOneThetaClockBreachedAt40 == 0 && ghostMvOneThetaClockSince40 == 0
        && ghostMvOneThetaClockHeldSince40 == 0 && ghostMvOneThetaClockBelowFor40 == 0
        && ghostMvOneThetaClockPausedFor40 == 0 && ghostMvOneThetaClockPauseStartedAt40 == 0,
        "SCOPE: the theta clock empty, as registration leaves it");
    vpammPinLedgerCVL(ghostMvOneCurrencyVpammKeyHooks, pid, MV_DESK_POINT_POOL_RT(), MV_DESK_POINT_POOL_FT());
}

// The whole starting state. The call is the core's first of its block, so the desk's block price is the live one.
function setupMvDeskOpeningPricePoint(env e, bytes32 id, int256 amount, uint256 deskPrice, address recipient,
    bytes data)
{
    SETUP_MV(e, e);
    mvDeskPointCore(e, id, amount, deskPrice);
    setupPoolManagerUnlocked(_MetaVifi.poolManager());
    mvDeskPointPool(e, recipient, data);
    DataTypes.OtcSnapshot w = _MetaVifi.otcSnapshot(e, id);
    require(to_mathint(w.blockLow) != e.block.number % 2^32, "SCOPE: the call is the core's first of its block");
}

// The RT the call sold into the pool, and the FT the pool gave for it.
function mvDeskPointSwap() returns (mathint, mathint) {
    address pm = _MetaVifi.poolManager();
    return (ghostERC20Balances128[ghostMvOneCurrencyRt][pm] - MV_DESK_POINT_POOL_RT(),
        MV_DESK_POINT_POOL_FT() - ghostERC20Balances128[ghostMvOneCurrencyFt][pm]);
}

// The PoolManager model leaves the swap's output free; v4's curve pays a smaller sale at least a larger one's average.
function mvDeskPointPoolPaysItsCurve() {
    mathint rtIn;
    mathint ftOut;
    rtIn, ftOut = mvDeskPointSwap();
    require(rtIn > MV_DESK_POINT_RT_SOLD_ALONE()
        || (ftOut + 2) * MV_DESK_POINT_RT_SOLD_ALONE() >= rtIn * MV_DESK_POINT_SWAP_FT_ALONE(),
        "TRUSTED: v4 pays a smaller sale at least a larger one's average price, two raw units of rounding aside");
}
