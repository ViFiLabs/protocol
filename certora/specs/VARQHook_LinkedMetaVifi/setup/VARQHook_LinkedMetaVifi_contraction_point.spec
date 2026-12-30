import "VARQHook_LinkedMetaVifi_contraction.spec";
import "../../MetaVifi/setup/core/MetaVifi_deployment_bounds.spec";

// The QM contraction point, for a door of one FT in or one USDC out: the swap's pins, the registration point's state,
// its further values and the answers after the door at v4's and the deployment's values. Only adds requires.

// One concrete exact FT input: one listed venue, one FT in, no hook data, the PoolManager forwarding, a swapper
// outside the scene.
function qmPinExactInputContraction(env e, address sender, Hooks.SwapParams params, bytes hookData) {
    require(ghostMvAycVenuesLength == 1, "SCOPE: one listed AYC venue");
    require(params.amountSpecified == -1000000000000000000, "SCOPE: one FT exact in (a negative amount is exact in)");
    require(hookData.length == 0, "SCOPE: no hook data");
    require(e.msg.sender == _VARQHook.poolManager(), "SCOPE: the PoolManager forwards the swap");
    require(sender != _MetaVifi && sender != _VARQHook && sender != _HelperCVL && sender != 0,
        "SCOPE: a swapper outside the scene");
}

// One concrete exact USDC output: one listed venue, one USDC out, no hook data, the PoolManager forwarding, a swapper
// outside the scene.
function qmPinExactOutputContraction(env e, address sender, Hooks.SwapParams params, bytes hookData) {
    require(ghostMvAycVenuesLength == 1, "SCOPE: one listed AYC venue");
    require(params.amountSpecified == 1000000, "SCOPE: one USDC exact out (a positive amount is exact out)");
    require(hookData.length == 0, "SCOPE: no hook data");
    require(e.msg.sender == _VARQHook.poolManager(), "SCOPE: the PoolManager forwards the swap");
    require(sender != _MetaVifi && sender != _VARQHook && sender != _HelperCVL && sender != 0,
        "SCOPE: a swapper outside the scene");
}

// The registration point's state: the deployment's configuration by the shared bounds, and the supplies, escrow and
// pool a registration with the deployment's genesis set leaves (supply ratio 1329, the pool at the premium).
function qmPinContractionPointState(env e) {
    address pm = _MetaVifi.poolManager();
    require(ghostMvCurrencyIdsLength == 1 && !ghostMvOneCurrencyTerminated, "UNSAFE: one live currency");
    dbOneCurrencyDeploymentParameters(e);
    dbOneCurrencyRegistration(_MetaVifi.usdc(), pm);
    dbHookFlags(ghostMvOneCurrencyVpammKeyHooks, DB_VPAMM_HOOK_FLAGS());
    dbHookFlags(ghostMvOneCurrencySsammKeyHooks, DB_SSAMM_HOOK_FLAGS());
    dbOneCurrencyClockState(e);
    require(ghostMvOneCurrencyVpammKeyTickSpacing24 == 60 && !ghostMvOneCurrencyFtIsCurrency0,
        "UNSAFE: the vpAMM at the config's tick spacing, FT as currency1");
    require(ghostERC20TotalSupply256[ghostMvOneCurrencyFt] == 66450000000000000000000000
        && ghostERC20TotalSupply256[ghostMvOneCurrencyRt] == 50000000000000000000000,
        "UNSAFE: the supplies a registration with the deployment's genesis set mints, a supply ratio of 1329");
    require(ghostMvOneCurrencySU256 == 100000000000 && ghostMvOneCurrencyHU256 == 0
        && ghostMvOneCurrencyXR256 == 50000000000000000000000,
        "UNSAFE: the escrow, hub and pooled redemption books such a registration leaves, its hub moved into escrow");
    bytes32 pid = ghostPoolManagerPoolId(ghostMvOneCurrencyVpammKeyCurrency0, ghostMvOneCurrencyVpammKeyCurrency1,
        require_uint24(ghostMvOneCurrencyVpammKeyFee24), require_int24(ghostMvOneCurrencyVpammKeyTickSpacing24),
        ghostMvOneCurrencyVpammKeyHooks);
    bytes32 position = ghostPoolManagerPositionKey(_MetaVifi, -887220, 887220, to_bytes32(0));
    require(ghostPoolManagerSqrtPriceX96[pm][pid] == 645843177804368339026270910302
        && ghostPoolManagerPositionLiquidity128[pm][pid][position] == 407584347098855110093601,
        "UNSAFE: the core's full-range vpAMM position at the premium, holding the genesis legs");
    vpammPinLedgerCVL(ghostMvOneCurrencyVpammKeyHooks, pid, 50000000000000000000000, 3322500000000000000000000);
}

// The core scene's holder definitions, which this scene does not import, word for word.
definition MV_HOLDER_HOLDS_NONE(address token, mathint i, address core, address pm) returns bool =
    ghostErc20AccountsValues[token][i] == core || ghostErc20AccountsValues[token][i] == pm
    || ghostERC20Balances128[token][ghostErc20AccountsValues[token][i]] == 0;

definition MV_HELD_ONLY_BY(address token, address core, address pm) returns bool =
    MV_HOLDER_HOLDS_NONE(token, 0, core, pm) && MV_HOLDER_HOLDS_NONE(token, 1, core, pm)
    && MV_HOLDER_HOLDS_NONE(token, 2, core, pm) && MV_HOLDER_HOLDS_NONE(token, 3, core, pm)
    && MV_HOLDER_HOLDS_NONE(token, 4, core, pm);

// The point's further values: nothing parked, the PoolManager holding the position, no pause, desk or vault book yet,
// the venue ramp and the core's constructor values at the deployment's config, and the hook holding neither leg.
function qmPinAnsweredPointState(env e) {
    address pm = _MetaVifi.poolManager();
    address ft = ghostMvOneCurrencyFt;
    address rt = ghostMvOneCurrencyRt;
    require(ghostMvOneCurrencyZF256 == 0 && ghostMvOneCurrencyZR256 == 0,
        "SCOPE: nothing parked, a chosen start: a registration parks 49,173,000 FT");
    require(ghostERC20Balances128[ft][_MetaVifi] == 0 && ghostERC20Balances128[rt][_MetaVifi] == 0,
        "SCOPE: the core holds neither leg, nothing being parked");
    require(ghostERC20Balances128[rt][pm] == 50000000000000000000000
        && ghostERC20Balances128[ft][pm] == 3322500000000000000000000,
        "SCOPE: the PoolManager holds the core's full-range position's two legs");
    require(MV_HELD_ONLY_BY(rt, _MetaVifi, pm),
        "SCOPE: no holder of the redemption token but the core and the PoolManager, as registration mints it");
    require(ghostERC20Balances128[_MetaVifi.usdc()][_MetaVifi] == 100000000000,
        "SCOPE: the core's idle USDC is its currency's escrow");
    require(ghostMvAResU256 == 0 && ghostMvAU256 == 0 && ghostMvTU256 == 0,
        "SCOPE: no vault float, reservation or vault USDC book yet");
    require(ghostMvPausedUntil256 == 0 && ghostMvPausedUntilOfZero256 == 0 && ghostMvOnePausedUntilOf256 == 0,
        "SCOPE: no pause ever set");
    require(ghostMvOneCosignedAtOf256 == 0 && ghostMvOneDefendWindowStartOf256 == 0 && ghostMvOneDefendSpentOf256 == 0,
        "SCOPE: no co-sign, no defend window and no defend spend yet");
    require(!ghostMvOneThetaClockBelow && ghostMvOneThetaClockBreachedAt40 == 0 && ghostMvOneThetaClockSince40 == 0
        && ghostMvOneThetaClockHeldSince40 == 0 && ghostMvOneThetaClockBelowFor40 == 0
        && ghostMvOneThetaClockPausedFor40 == 0 && ghostMvOneThetaClockPauseStartedAt40 == 0,
        "SCOPE: the theta clock empty, as registration leaves it");
    require(ghostMvAycRampInitialBps256 == 500 && ghostMvAycRampStepBps256 == 500
        && ghostMvAycRampCeilingBps256 == 4000 && ghostMvAycRampWindow256 == 604800,
        "SCOPE: the venue ramp at the deployment's config");
    require(ghostMvAdapter == 0, "SCOPE: no deprecated adapter");
    require(ghostMvOneOtcFloorZF128 == 0 && ghostMvOneOtcFloorZR128 == 0, "SCOPE: the OTC floors never set");
    require(_MetaVifi.thetaMinFloor() == 10000000000000000 && _MetaVifi.rrMax(e) == 1500000000000000000
        && _MetaVifi.pauseMax(e) == 604800,
        "SCOPE: the core's constructor values at the deployment's config");
    require(_MetaVifi.defendWindow(e) == 86400 && _MetaVifi.defendCapBps(e) == 2500,
        "SCOPE: the defend window and cap at the deployment's config");
    require(ghostERC20Balances128[ft][_VARQHook] == 0 && ghostERC20Balances128[_MetaVifi.usdc()][_VARQHook] == 0,
        "SCOPE: the hook holds neither the FT nor the USDC between swaps");
}

// The answers the QM contraction point leaves free to a door of one FT in or one USDC out, required after the door at
// the values v4 and the deployment give there; the hook's own callback pays the core from the PoolManager.
function qmContractionAnswersAtThePoint(env e, mathint ftIn, mathint ftCharged, mathint rtBought, mathint usdcOut,
    mathint priceAfter, mathint tickAfter) {
    address pm = _MetaVifi.poolManager();
    address usdc = _MetaVifi.usdc();
    address ft = ghostMvOneCurrencyFt;
    address rt = ghostMvOneCurrencyRt;
    address ssHook = ghostMvOneCurrencySsammKeyHooks;
    bytes32 pid = ghostPoolManagerPoolId(ghostMvOneCurrencyVpammKeyCurrency0, ghostMvOneCurrencyVpammKeyCurrency1,
        require_uint24(ghostMvOneCurrencyVpammKeyFee24), require_int24(ghostMvOneCurrencyVpammKeyTickSpacing24),
        ghostMvOneCurrencyVpammKeyHooks);
    require(ghostSqrtPriceAtTick(-887220) == 4306310044
        && ghostSqrtPriceAtTick(887220) == 1457652066949847389969617340386294118487833376468,
        "SCOPE: the TickMath summary's prices at the full range's two ticks, v4's own");
    require(ghostPoolManagerUnlocked[pm] && ghostPoolManagerLpFee24[pm][pid] == 0,
        "SCOPE: the PoolManager's lock open, as the door requires, and the pool's fee its key's zero");
    require(ghostPoolManagerSqrtPriceX96[pm][pid] == priceAfter && ghostPoolManagerTick[pm][pid] == tickAfter
        && ghostPoolManagerLiquidity128[pm][pid] == 407584347098855110093601,
        "SCOPE: the pool after the core's swap at v4's price and tick, its liquidity the full-range position's");
    require(ghostERC20Balances128[ft][pm] == 3322500000000000000000000 - ftIn + ftCharged
        && ghostERC20Balances128[rt][pm] == 50000000000000000000000 - rtBought,
        "SCOPE: the PoolManager's legs after the hook's take and the core's swap, at v4's");
    require(ghostERC20Balances128[ft][_MetaVifi] == ghostMvOneCurrencyZF256
        && ghostERC20Balances128[rt][_MetaVifi] == ghostMvOneCurrencyZR256
        && ghostERC20Balances128[usdc][_MetaVifi] == 100000000000 - usdcOut,
        "SCOPE: the core holds its parked books and its escrow less the exit's USDC");
    require(ghostERC20Balances128[ft][_VARQHook] == 0 && ghostERC20Balances128[usdc][_VARQHook] == 0,
        "SCOPE: the hook keeps neither the FT nor the USDC it passes on");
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
