// NGN near its registration, v4's rounding kept, the desk open both ways: a sale and a way back in one block.

import "MetaVifi_otc_slice_definitions.spec";
import "../../../shared/libraries/TickMath.spec";

using OtcLib as _MvTripOtcLib;

methods {
    function _OtcSlice.recordOf(bytes32) external returns (DataTypes.OtcSnapshot memory) envfree;
}

// The USDC the buyer spends, 1,000 USDC in 6 decimals.
definition MV_DESK_TRIP_USDC_IN() returns mathint = 1000000000;

// The fiat tokens the desk sells for it, about 1,392,659.10, and buys back.
definition MV_DESK_TRIP_FIAT() returns mathint = 1392659099999999999999002;

// The USDC the desk pays for them, 996.004: the fee of 0.2% is taken on each leg.
definition MV_DESK_TRIP_USDC_BACK() returns mathint = 996004000;

// The two legs' fees, 3.996 USDC.
definition MV_DESK_TRIP_FEES() returns mathint = 3996000;

// The parked fiat tokens near genesis: v4's figure, 4 raw units over what the code's registration parks.
definition MV_DESK_TRIP_PARKED_FIAT() returns mathint = 49173000000000000000000004;

// An address that is no precompile, no low test address, not the core's stand-in and not the desk's library.
definition MV_DESK_TRIP_OWN_ADDRESS(address a) returns bool =
    to_mathint(a) > 65535 && a != _OtcSlice && a != _MvTripOtcLib;

// The currency's settings, as the deployment's config gives them, and its rate still the genesis one.
function mvDeskTripSettings(env e, bytes32 ccy) {
    // (config: config/ngn.config.toml currency.fee.gamma, currency.fee.alpha_bps)
    require(_OtcSlice.currencies[ccy].gamma == 2000000000000000 && _OtcSlice.currencies[ccy].alphaBps == 10000,
        "UNSAFE: only the client's 20 bps swap fee is checked, all of it to the vault");
    // (config: config/ngn.config.toml currency.genesis.provision, currency.genesis.buffer)
    require(_OtcSlice.currencies[ccy].provision == 100000000000
        && _OtcSlice.currencies[ccy].buffer == 500000000000000000,
        "SCOPE: the provision of 100,000 USDC and the half of it held as headroom, as the config sets");
    // (config: config/ngn.config.toml currency.8453.premium, zk_oracle.genesis_rate)
    require(_OtcSlice.currencies[ccy].premium == 66450000000000000000
        && _OtcSlice.currencies[ccy].genesisOr == 1329000000000000000000,
        "SCOPE: the vpAMM's opening premium of 66.45 and the genesis rate of 1,329, as the config sets");
    address gate = _OtcSlice.rateSourceOf(ccy);
    // (config: config/ngn.config.toml zk_oracle.genesis_rate, -, zk_oracle.tau_stale, -)
    require(ghostOgCvlRate256[gate][ccy] == 1329000000000000000000 && !ghostOtcSlicePrintPending[gate][ccy]
        && ghostOgCvlAcceptedAt64[gate][ccy] == 1795215600 && ghostOgCvlTauStale64[gate][ccy] == 259200
        && e.block.timestamp == 1795219200,
        "SCOPE: a rate still at the genesis rate, accepted an hour before the two trades, no newer one waiting");
}

// The books a deposit of 1,000,000 USDC and the registration leave: no hub, no fee, no fill yet.
function mvDeskTripBooks(bytes32 ccy) {
    require(ghostERC20TotalSupply256[_OtcSlice.fiatTokenOf(ccy)] == 66450000000000000000000000
        && ghostERC20TotalSupply256[_OtcSlice.redemptionTokenOf(ccy)] == 50000000000000000000000,
        "SCOPE: the two supplies the registration mints, a supply ratio of 1329");
    require(_OtcSlice.sUOf(ccy) == 100000000000 && _OtcSlice.hUOf(ccy) == 0 && _OtcSlice.qUOf(ccy) == 0
        && _OtcSlice.bUOf(ccy) == 0 && _OtcSlice.rentPerShareOf(ccy) == 0,
        "SCOPE: the escrow the registration fills, and no hub, fee or rent yet");
    require(to_mathint(_OtcSlice.zFOf(ccy)) == MV_DESK_TRIP_PARKED_FIAT() && !_OtcSlice.terminatedOf(ccy),
        "SCOPE: the parked fiat tokens with v4's rounding kept, the currency live");
    require(_OtcSlice.floatOf() == 907500000000, "SCOPE: the vault float the deposit and the registration leave");
    require(ghostOtcSliceShares256[_OtcSlice.ssammHookOf(ccy)] == 27909000000000000000000000,
        "SCOPE: the stable pool's shares at the Issuer's genesis seed");
}

// The desk: both doors posted at 1,390 a dollar, half the genesis parked fiat kept back, and nothing recorded yet.
function mvDeskTripDesk(env e, bytes32 ccy) {
    require(_OtcSlice.otcOf[ccy].pFwd == 1390000000000000000000 && _OtcSlice.otcOf[ccy].pRev == 1390000000000000000000
        && _OtcSlice.otcOf[ccy].floorZF == 500000000000000000,
        "SCOPE: both doors posted at 1,390, half the genesis parked fiat kept back");
    require(_OtcSlice.netFiatOf(ccy) == 0 && _OtcSlice.netUsdcOf(ccy) == 0, "SCOPE: no desk fill yet");
    DataTypes.OtcSnapshot w = _OtcSlice.recordOf(ccy);
    require(w.sBlock == 0 && w.mark == 0 && w.blockLow == 0 && w.markTime == 0 && e.block.number == 40000000,
        "SCOPE: the desk's record empty, as no trade has touched the core, at a block number past zero");
}

// The vpAMM near genesis: its key, v4's price and position, and its two legs with v4's rounding kept.
function mvDeskTripPool(bytes32 ccy) {
    address pm = _OtcSlice.poolManagerOf();
    address ft = _OtcSlice.fiatTokenOf(ccy);
    address rt = _OtcSlice.redemptionTokenOf(ccy);
    address vpHook = _OtcSlice.currencies[ccy].vpammKey.hooks;
    // (config: config/ngn.config.toml currency.vpamm.fee, currency.vpamm.tick_spacing)
    require(_OtcSlice.currencies[ccy].vpammKey.currency0 == rt && _OtcSlice.currencies[ccy].vpammKey.currency1 == ft
        && _OtcSlice.currencies[ccy].vpammKey.fee == 0 && _OtcSlice.currencies[ccy].vpammKey.tickSpacing == 60
        && !_OtcSlice.currencies[ccy].ftIsCurrency0 && to_mathint(rt) < to_mathint(ft),
        "SCOPE: the vpAMM's key as the config sets it, the redemption token sorted first");
    bytes32 pid = ghostPoolManagerPoolId(rt, ft, 0, 60, vpHook);
    bytes32 position = ghostPoolManagerPositionKey(_OtcSlice, -887220, 887220, to_bytes32(0));
    require(ghostPoolManagerSqrtPriceX96[pm][pid] == 645843177804368339026270910302
        && ghostPoolManagerTick[pm][pid] == 41966
        && ghostPoolManagerLiquidity128[pm][pid] == 407584347098855110096319
        && ghostPoolManagerPositionLiquidity128[pm][pid][position] == 407584347098855110096319,
        "SCOPE: the vpAMM at its opening price, the core's full-range position its only liquidity");
    require(ghostSqrtPriceAtTick(-887220) == 4306310044
        && ghostSqrtPriceAtTick(887220) == 1457652066949847389969617340386294118487833376468,
        "SAFE: the two full-range prices at TickMath's own values, which the scene leaves to a monotone ghost");
    vpammPinLedgerCVL(vpHook, pid, 49999999999999999978180, 3322499999999999999999996);
}

// The tokens, the gate, the PoolManager and the two hooks, each a contract of its own.
function mvDeskTripContractsApart(bytes32 ccy) {
    address pm = _OtcSlice.poolManagerOf();
    address ft = _OtcSlice.fiatTokenOf(ccy);
    address rt = _OtcSlice.redemptionTokenOf(ccy);
    address gate = _OtcSlice.rateSourceOf(ccy);
    address vpHook = _OtcSlice.currencies[ccy].vpammKey.hooks;
    address ssHook = _OtcSlice.ssammHookOf(ccy);
    require(MV_DESK_TRIP_OWN_ADDRESS(pm) && MV_DESK_TRIP_OWN_ADDRESS(ft) && MV_DESK_TRIP_OWN_ADDRESS(rt)
        && MV_DESK_TRIP_OWN_ADDRESS(gate) && MV_DESK_TRIP_OWN_ADDRESS(vpHook) && MV_DESK_TRIP_OWN_ADDRESS(ssHook),
        "SCOPE: no token, hook or neighbour of the core is the core, the desk's library or a precompile");
    require(pm != ft && pm != rt && pm != gate && pm != vpHook && pm != ssHook && ft != gate && rt != gate
        && ft != vpHook && ft != ssHook && rt != vpHook && rt != ssHook && gate != vpHook && gate != ssHook
        && vpHook != ssHook,
        "SCOPE: the tokens, the gate, the PoolManager and the two hooks are six contracts");
    // ViFiFactory's flags: vpAMM 1<<13 | 1<<11 | 1<<7 | 1<<5 | 1<<3, ssAMM 1<<13 | 1<<11 | 1<<9 | 1<<7 | 1<<3
    require(to_mathint(vpHook) % 16384 == 10408 && to_mathint(ssHook) % 16384 == 10888,
        "SCOPE: each hook's address carries the flags the factory demands");
}

// The exit root of the fiat in circulation before the first leg and after it, the only two sizes the desk values.
function mvDeskTripExitRoots() {
    require(ghostOtcSliceRootSolved(13954500000000000000000001, 50000000000000000000333, 3322500000000000000022149,
            1329000000000000000000)
        && ghostOtcSliceRoot(13954500000000000000000001, 50000000000000000000333, 3322500000000000000022149,
            1329000000000000000000) == 9884033678782713277319
        && ghostOtcSliceRootSolved(15347159099999999999999003, 50000000000000000000333, 3322500000000000000022149,
            1329000000000000000000)
        && ghostOtcSliceRoot(15347159099999999999999003, 50000000000000000000333, 3322500000000000000022149,
            1329000000000000000000) == 10854670994740987636557,
        "UNSAFE: the exit's size for these two amounts answers ExitMath's own integers, worked out by hand");
}

// The whole start, and the first call of its block.
function setupMvDeskSameBlockTrip(env e, bytes32 ccy) {
    require(ccy != to_bytes32(0), "SAFE: the gate refuses to register the zero currency id");
    otcSliceScene(ccy);
    mvDeskTripSettings(e, ccy);
    mvDeskTripBooks(ccy);
    mvDeskTripDesk(e, ccy);
    mvDeskTripPool(ccy);
    mvDeskTripContractsApart(ccy);
    mvDeskTripExitRoots();
}
