// The core after two vault deposits and one registration. Own file: the older point has no fee and no vault float.

import "../../MetaVifi_state/MetaVifi_valid_state.spec";
import "MetaVifi_mark_termination_solo.spec";
import "../core/MetaVifi_deployment_bounds.spec";

// nav before the close, 99,865.966321 USDC in WAD, the float of 9,750 and the books less the fiat's exit value.
definition MV_NAV_BEFORE_GENESIS_CLOSE() returns mathint = 99865966321000000000000;

// nav after the close, 99,749.999999 USDC in WAD, the escrow keeping the holders' claim at the mark.
definition MV_NAV_AFTER_GENESIS_CLOSE() returns mathint = 99749999999000000000000;

// The books near what a registration with the deployment's genesis set leaves. The pooled and parked figures keep
// v4's rounding and are not the code's.
function mvPinNavGenesisBooks() {
    address pm = _MetaVifi.poolManager();
    address ft = ghostMvOneCurrencyFt;
    address rt = ghostMvOneCurrencyRt;
    require(ghostMvCurrencyIdsLength == 1 && !ghostMvOneCurrencyTerminated, "UNSAFE: one live currency");
    // (config: config/ngn.config.toml currency.vpamm.tick_spacing)
    require(ghostMvOneCurrencyVpammKeyTickSpacing24 == 60 && !ghostMvOneCurrencyFtIsCurrency0,
        "UNSAFE: the vpAMM at the config's tick spacing, FT as currency1");
    require(ghostERC20TotalSupply256[ft] == 66450000000000000000000000
        && ghostERC20TotalSupply256[rt] == 50000000000000000000000,
        "UNSAFE: the supplies the genesis set mints, a supply ratio of 1329");
    require(ghostMvOneCurrencySU256 == 100000000000 && ghostMvOneCurrencyHU256 == 0
        && ghostMvOneCurrencyXR256 == 49999999999999999978180,
        "UNSAFE: the escrow and hub a registration leaves; the pooled redemption book with v4's rounding");
    require(ghostMvOneCurrencyZF256 == 49173000000000000000000004 && ghostMvOneCurrencyZR256 == 21820,
        "UNSAFE: the parked books with v4's rounding kept; the code's registration parks no RT");
    bytes32 pid = ghostPoolManagerPoolId(ghostMvOneCurrencyVpammKeyCurrency0, ghostMvOneCurrencyVpammKeyCurrency1,
        require_uint24(ghostMvOneCurrencyVpammKeyFee24), require_int24(ghostMvOneCurrencyVpammKeyTickSpacing24),
        ghostMvOneCurrencyVpammKeyHooks);
    bytes32 position = ghostPoolManagerPositionKey(_MetaVifi, -887220, 887220, to_bytes32(0));
    require(ghostPoolManagerSqrtPriceX96[pm][pid] == 645843177804368339026270910302
        && ghostPoolManagerPositionLiquidity128[pm][pid][position] == 407584347098855110096319,
        "UNSAFE: the core's full-range vpAMM position at the premium, holding the genesis legs");
    require(ghostERC20Balances128[ft][_MetaVifi] == 49173000000000000000000004
        && ghostERC20Balances128[rt][_MetaVifi] == 21820,
        "SCOPE: the core holds the parked fiat and the parked RT, no more");
    require(ghostERC20Balances128[rt][pm] == 49999999999999999978180
        && ghostERC20Balances128[ft][pm] == 3322499999999999999999996,
        "SCOPE: the PoolManager holds the two vpAMM legs at v4's residue, not the code's genesis legs");
    require(MV_HELD_ONLY_BY(rt, _MetaVifi, pm),
        "SCOPE: no holder of the redemption token but the core and the PoolManager, as registration mints it");
    vpammPinLedgerCVL(ghostMvOneCurrencyVpammKeyHooks, pid, 49999999999999999978180, 3322499999999999999999996);
}

// The vault's books after two deposits of 50,000 USDC, each at the 0.25% entry fee, and a registration paid from them.
function mvPinNavGenesisVaultBooks() {
    require(ghostMvAU256 == 9750000000 && ghostMvTU256 == 250000000 && ghostMvAResU256 == 0,
        "UNSAFE: the vault float two deposits of 50,000 USDC and the registration leave, nothing reserved");
    require(ghostERC20Balances128[_MetaVifi.usdc()][_MetaVifi] == 110000000000,
        "SCOPE: the core's idle USDC is the escrow, the float and the manager's fees");
}

// The parameters the deployment's config gives the currency, and its genesis rate.
function mvPinNavGenesisParameters() {
    require(ghostMvOneCurrencyGamma256 == 2000000000000000 && ghostMvOneCurrencyAlphaBps256 == 10000,
        "UNSAFE: only the client's 20 bps swap fee is checked, all of it to the vault");
    require(ghostMvOneCurrencyQU256 == 0 && ghostMvOneCurrencyBU256 == 0,
        "SCOPE: no fee or rent booked yet, as a registration leaves them");
    require(ghostMvOneOtcPremiumLimit128 == 0 && ghostMvOneOtcPRev128 == 0,
        "SCOPE: the OTC desk never set, so no fill");
    // (config: config/ngn.config.toml currency.genesis.provision, currency.genesis.buffer, currency.8453.premium,
    // zk_oracle.genesis_rate)
    require(ghostMvOneCurrencyProvision256 == 100000000000 && ghostMvOneCurrencyBuffer256 == 500000000000000000
        && ghostMvOneCurrencyPremium256 == 66450000000000000000
        && ghostMvOneCurrencyGenesisOr256 == 1329000000000000000000,
        "SCOPE: the deployment's genesis fields, which GenesisMath.construct and the registration's draw admit");
    // (config: config/ngn.config.toml currency.theta_min)
    require(ghostMvOneThetaMinOf256 == 100000000000000000, "SCOPE: the theta floor at the deployment's config");
    // (config: config/ngn.config.toml zk_oracle.genesis_rate, -, zk_oracle.tau_stale)
    require(ghostOgCvlRate256[ghostMvOneCurrencyRateSource][ghostMvCurrencyIdOne] == 1329000000000000000000
        && ghostOgCvlAcceptedAt64[ghostMvOneCurrencyRateSource][ghostMvCurrencyIdOne] == 1794787200
        && ghostOgCvlTauStale64[ghostMvOneCurrencyRateSource][ghostMvCurrencyIdOne] == 259200,
        "SCOPE: the genesis rate, accepted a day before the calls and inside the config's window of three days");
}

// The clocks, venues and constructor values of a new deployment. The rule sets the co-sign's time.
function mvPinNavGenesisSurroundings(env e) {
    dbOneCurrencyRegistration(_MetaVifi.usdc(), _MetaVifi.poolManager());
    dbHookFlags(ghostMvOneCurrencyVpammKeyHooks, DB_VPAMM_HOOK_FLAGS());
    dbHookFlags(ghostMvOneCurrencySsammKeyHooks, DB_SSAMM_HOOK_FLAGS());
    dbHookFlags(ghostMvOneCurrencyVarqKeyHooks, DB_VARQ_HOOK_FLAGS());
    dbOneCurrencyClockState(e);
    require(ghostMvPausedUntil256 == 0 && ghostMvPausedUntilOfZero256 == 0 && ghostMvOnePausedUntilOf256 == 0,
        "SCOPE: no pause ever set");
    require(ghostMvOneDefendWindowStartOf256 == 0 && ghostMvOneDefendSpentOf256 == 0,
        "SCOPE: no defend window or spend yet");
    require(!ghostMvOneThetaClockBelow && ghostMvOneThetaClockBreachedAt40 == 0 && ghostMvOneThetaClockSince40 == 0
        && ghostMvOneThetaClockHeldSince40 == 0 && ghostMvOneThetaClockBelowFor40 == 0
        && ghostMvOneThetaClockPausedFor40 == 0 && ghostMvOneThetaClockPauseStartedAt40 == 0,
        "SCOPE: the theta clock empty, as registration leaves it");
    require(ghostMvAycVenuesLength == 0, "UNSAFE: no venue listed, as the Base deployment's approved list is empty");
    require(!ghostMvAycListed[ghostMvVenueOne] && !ghostMvAycListed[ghostMvVenueTwo]
        && !ghostMvAycClosed[ghostMvVenueOne] && !ghostMvAycClosed[ghostMvVenueTwo]
        && ghostMvAycParamsExposureCap256[ghostMvVenueOne] == 0 && ghostMvAycParamsExposureCap256[ghostMvVenueTwo] == 0
        && ghostMvAycParamsMaxGainBps256[ghostMvVenueOne] == 0 && ghostMvAycParamsMaxGainBps256[ghostMvVenueTwo] == 0
        && ghostMvAycParamsMaxAge256[ghostMvVenueOne] == 0 && ghostMvAycParamsMaxAge256[ghostMvVenueTwo] == 0
        && ghostMvAycParamsFreezeWindow256[ghostMvVenueOne] == 0
        && ghostMvAycParamsFreezeWindow256[ghostMvVenueTwo] == 0
        && ghostMvAycSilentSince256[ghostMvVenueOne] == 0 && ghostMvAycSilentSince256[ghostMvVenueTwo] == 0
        && ghostMvAycCapRaisedAt256[ghostMvVenueOne] == 0 && ghostMvAycCapRaisedAt256[ghostMvVenueTwo] == 0
        && ghostMvAycMarked256[ghostMvVenueOne] == 0 && ghostMvAycMarked256[ghostMvVenueTwo] == 0,
        "SCOPE: the two pinned venues' rows empty, neither ever listed");
    // (config: config.toml ayc.ramp.initial_bps, ayc.ramp.step_bps, ayc.ramp.ceiling_bps, ayc.ramp.window)
    require(ghostMvAycRampInitialBps256 == 500 && ghostMvAycRampStepBps256 == 500
        && ghostMvAycRampCeilingBps256 == 4000 && ghostMvAycRampWindow256 == 604800,
        "SCOPE: the venue ramp at the deployment's config");
    require(ghostMvAdapter == 0, "SCOPE: no deprecated adapter");
    require(ghostMvOneOtcFloorZF128 == 0 && ghostMvOneOtcFloorZR128 == 0, "SCOPE: the OTC floors never set");
    // (config: config.toml termination.theta_min_floor, core.rr_max, governance.windows.pause_max)
    require(_MetaVifi.thetaMinFloor() == 10000000000000000 && _MetaVifi.rrMax() == 1500000000000000000
        && _MetaVifi.pauseMax() == 604800,
        "SCOPE: the core's constructor values at the deployment's config");
    // (config: config.toml governance.windows.defend_window, governance.caps.defend_cap_bps)
    require(_MetaVifi.defendWindow(e) == 86400 && _MetaVifi.defendCapBps(e) == 2500,
        "SCOPE: the defend window and cap at the deployment's config");
    require(ghostSqrtPriceAtTick(-887220) == 4306310044
        && ghostSqrtPriceAtTick(887220) == 1457652066949847389969617340386294118487833376468,
        "SAFE: the two full-range prices at TickMath's own values, which the scene leaves to a monotone ghost");
}

// The whole point, the exit root as ExitMath computes it for the fiat the Issuer holds.
function mvPinNavGenesisPoint(env e) {
    mvPinNavGenesisBooks();
    mvPinNavGenesisVaultBooks();
    mvPinNavGenesisParameters();
    mvPinNavGenesisSurroundings(e);
    require(ghostOptimalR(13954500000000000000000001, 50000000000000000000333, 3322500000000000000022149,
        1329000000000000000000) == 9884033678782713277319,
        "PROVED: exitMathOptimalRAtTheGenesisBooksIsTheCodesSize");
}
