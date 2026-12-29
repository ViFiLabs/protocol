// The points where the desk fills a whole trade: their starting states and the cuts of what a whole fill never runs.

import "../../MetaVifi_state/MetaVifi_valid_state.spec";
import "../core/MetaVifi_solo.spec";
import "../core/MetaVifi_cw3.spec";
import "../core/MetaVifi_baseline_cuts.spec";

methods {
    // SAFE: whether a newer print waits at the gate is a free answer per gate and currency (OracleGate.isPending)
    function _.isPending(bytes32 currencyId) external
        => ghostMvWholeFillPrintPending[calledContract][currencyId] expect bool UNRESOLVED;

    // SAFE: the exit root feeds only the desk's NAV cap, which the next two entries answer
    function ExitMath.tryOptimalR(uint256, uint256, uint256, uint256) internal returns (bool, uint256) => NONDET;

    // UNSAFE: the desk's NAV cap never clips the fill; a clipped fill is not checked
    function OtcLib._clipForward(OtcLib.Standing memory, uint256, uint256, uint256 asked) internal
        returns (uint256) => mvWholeFillClipCVL(asked);
    function OtcLib._clipReverse(OtcLib.Standing memory, uint256, uint256 asked) internal
        returns (uint256) => mvWholeFillClipCVL(asked);

    // SCOPE: a trade the desk fills whole mints nothing and never exits through the pool
    function CoreLib.fundedR(DataTypes.Currency storage, uint256, uint256) internal
        returns (uint256) => mvWholeFillNoPoolLegCVL();
    function VARQLib._bookExit(mapping(bytes32 => uint256) storage, DataTypes.Currency storage, bytes32, uint256,
        uint256) internal returns (uint256) => mvWholeFillNoPoolLegCVL();
}

// Whether a newer accepted print waits at a gate for a currency.
persistent ghost mapping(address => mapping(bytes32 => bool)) ghostMvWholeFillPrintPending;

function mvWholeFillClipCVL(uint256 asked) returns uint256 {
    return asked;
}

function mvWholeFillNoPoolLegCVL() returns uint256 {
    require(false, "SCOPE: the case, the desk fills the whole trade");
    return 0;
}

// The live street price at both points, the protocol rate plus the vpAMM's price, FT per dollar, WAD.
definition MV_WHOLE_FILL_LIVE_PRICE() returns mathint = 1395449999999999999999;

// The FT an expansion gives per dollar at the reverse point before its fee: a rate of 1300e18 plus the funding rate,
// 1329/1300, times the vpAMM's price, each rounded down, WAD.
definition MV_WHOLE_FILL_EXPANSION_PRICE() returns mathint = 1367932346153846153799;

// The least price the setter takes at each point: half the live price for the forward door; for the reverse door the
// rate plus the opening premium, less four fees.
definition MV_WHOLE_FILL_LEAST_FORWARD_PRICE() returns mathint = 697724999999999999999;
definition MV_WHOLE_FILL_LEAST_REVERSE_PRICE() returns mathint = 1355518400000000000000;

// One live currency at the client's fee and genesis fields, a fresh rate, a thousand FT parked and the caller's hub.
function mvWholeFillBooks(env e, bytes32 id, uint256 rate, uint256 hub) {
    require(ghostMvCurrencyIdsLength == 1 && !ghostMvOneCurrencyTerminated && id == ghostMvCurrencyIdOne,
        "UNSAFE: the one live currency");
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
    // (config: config/ngn.config.toml -, zk_oracle.tau_stale, -)
    require(ghostOgCvlRate256[ghostMvOneCurrencyRateSource][ghostMvCurrencyIdOne] == to_mathint(rate)
        && ghostOgCvlAcceptedAt64[ghostMvOneCurrencyRateSource][ghostMvCurrencyIdOne] == 1794614400
        && ghostOgCvlTauStale64[ghostMvOneCurrencyRateSource][ghostMvCurrencyIdOne] == 259200
        && e.block.timestamp == 1794614401,
        "SCOPE: the point's rate, accepted one second before the call, fresh");
    require(ghostMvOneCurrencyZF256 == 1000000000000000000000 && ghostMvOneCurrencyHU256 == to_mathint(hub)
        && ghostMvOneCurrencySU256 == 100000000000,
        "SCOPE: a thousand FT parked, the point's hub, the whole provision in escrow");
    require(ghostERC20TotalSupply256[ghostMvOneCurrencyFt] == 1329000000000000000000000
        && ghostERC20TotalSupply256[ghostMvOneCurrencyRt] == 1000000000000000000000,
        "SCOPE: the two supplies, a protocol rate of 1329 FT per RT");
    require(ghostMvPausedUntil256 == 0 && ghostMvPausedUntilOfZero256 == 0 && ghostMvOnePausedUntilOf256 == 0,
        "SCOPE: no pause ever set");
}

// The pool, the holders, the ssAMM and the theta clock, scaled to the supplies.
function mvWholeFillPool(env e, address recipient, bytes data, uint256 hub) {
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
    require(ghostMvOneCurrencyXR256 == 1000000000000000000000 && ghostMvOneCurrencyZR256 == 0,
        "SCOPE: every redemption token pooled, none parked");
    require(MV_HELD_ONLY_BY(rt, _MetaVifi, pm) && ghostERC20Balances128[rt][pm] == 1000000000000000000000
        && ghostERC20Balances128[ft][pm] == 66450000000000000000000,
        "SCOPE: the PoolManager holds the position's two legs, and no holder but it and the core holds RT");
    require(ghostERC20Balances128[ft][_MetaVifi] == 1000000000000000000000
        && ghostERC20Balances128[usdc][_MetaVifi] == 100000000000 + hub,
        "SCOPE: the core holds its parked FT, its currency's escrow and the hub");
    require(e.msg.sender != _MetaVifi && e.msg.sender != pm,
        "SCOPE: a payer outside the core and the PoolManager");
    require(recipient != _MetaVifi && recipient != pm && recipient != 0,
        "SCOPE: a recipient outside the core and the PoolManager");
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
        && _MetaVifi.genesisDOfView(eG, ghostMvCurrencyIdOne) == seedD,
        "SCOPE: the naira's theta floor of 0.1 over the seed's D");
    require(!ghostMvOneThetaClockBelow && ghostMvOneThetaClockBreachedAt40 == 0 && ghostMvOneThetaClockSince40 == 0
        && ghostMvOneThetaClockHeldSince40 == 0 && ghostMvOneThetaClockBelowFor40 == 0
        && ghostMvOneThetaClockPausedFor40 == 0 && ghostMvOneThetaClockPauseStartedAt40 == 0,
        "SCOPE: the theta clock empty, as registration leaves it");
    vpammPinLedgerCVL(ghostMvOneCurrencyVpammKeyHooks, pid, 1000000000000000000000, 66450000000000000000000);
}

// The reverse point: a print of 1300 per dollar, under the protocol rate, the hub at 10 USDC and 1000 FT exact in.
function setupMvReverseWholeFillPoint(env e, bytes32 id, int256 amount, address recipient, bytes data) {
    SETUP_MV(e, e);
    mvWholeFillBooks(e, id, 1300000000000000000000, 10000000);
    require(amount == -1000000000000000000000, "SCOPE: 1000 FT exact in (a negative amount is exact in)");
    require(ghostMvOneOtcPRev128 >= MV_WHOLE_FILL_LEAST_REVERSE_PRICE(),
        "SCOPE: a posted reverse price the setter takes at these books (OtcLib._checkPost)");
    setupPoolManagerUnlocked(_MetaVifi.poolManager());
    mvWholeFillPool(e, recipient, data, 10000000);
    require(ghostERC20Balances128[ghostMvOneCurrencyFt][e.msg.sender] == 1000000000000000000000
        && ghostERC20Balances128[_MetaVifi.usdc()][recipient] == 0,
        "SCOPE: the payer holds the 1000 FT it owes, the recipient no USDC");
}

// The forward point: a rate one unit under the config's, no hub and 0.3 USDC exact in.
function setupMvForwardWholeFillPoint(env e, bytes32 id, int256 amount, address recipient, bytes data) {
    SETUP_MV(e, e);
    mvWholeFillBooks(e, id, 1328999999999999999999, 0);
    require(amount == -300000, "SCOPE: 0.3 USDC exact in (a negative amount is exact in)");
    require(ghostMvOneOtcPremiumLimit128 >= MV_WHOLE_FILL_LEAST_FORWARD_PRICE()
        && ghostMvOneOtcFloorZF128 == 10000000000000,
        "SCOPE: a posted forward price the setter takes, the FT floor at 1e-5 of the genesis parked FT");
    setupPoolManagerUnlocked(_MetaVifi.poolManager());
    mvWholeFillPool(e, recipient, data, 0);
    require(ghostERC20Balances128[_MetaVifi.usdc()][e.msg.sender] == 300000
        && ghostERC20Balances128[ghostMvOneCurrencyFt][recipient] == 0,
        "SCOPE: the payer holds the 0.3 USDC it owes, the recipient no FT");
}
