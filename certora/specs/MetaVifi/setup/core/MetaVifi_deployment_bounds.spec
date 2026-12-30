// The configuration a currency's registration writes, each value at what its writer admits; the constructor's own
// values, the venues' parameters and the ssAMM hook's are not bound here. Only adds requires.

using AirlockLib as _DbAirlockLib;
using AycLib as _DbAycLib;
using GuarantorLib as _DbGuarantorLib;
using MintLib as _DbMintLib;
using OtcLib as _DbOtcLib;
using TerminationLib as _DbTerminationLib;
using VARQLib as _DbVARQLib;
using WaterfallLib as _DbWaterfallLib;

// The core's external libraries. A leg the factory deploys, a hook it checks or a rate source it reads is never one.
definition DB_CORE_LIBRARY(address a) returns bool =
    a == _DbAirlockLib || a == _DbAycLib || a == _DbGuarantorLib || a == _DbOtcLib || a == _DbTerminationLib
    || a == _DbMintLib || a == _DbVARQLib || a == _DbWaterfallLib;

// A hook's v4 permission flags are the low fourteen bits of its address (Hooks.ALL_HOOK_MASK).
definition DB_HOOK_FLAGS(address hookAt) returns mathint = to_mathint(hookAt) % 16384;

// The flags ViFiFactory demands of each hook, bit for bit: ssAMM 1<<13 | 1<<11 | 1<<9 | 1<<7 | 1<<3,
// VARQ 1<<13 | 1<<11 | 1<<7 | 1<<3, vpAMM 1<<13 | 1<<11 | 1<<7 | 1<<5 | 1<<3.
definition DB_SSAMM_HOOK_FLAGS() returns mathint = 10888;
definition DB_VARQ_HOOK_FLAGS() returns mathint = 10376;
definition DB_VPAMM_HOOK_FLAGS() returns mathint = 10408;

// A block time the deployment's chain (Base, chain 8453, as the config names it) has passed: the first second of
// 2026 in UTC.
definition DB_CHAIN_TIME_FLOOR() returns mathint = 1767225600;

// A clock field the core writes from the block's time or clears: zero, or a block time from the floor to now.
definition DB_WRITTEN_AT(mathint t, mathint now) returns bool = t == 0 || (DB_CHAIN_TIME_FLOOR() <= t && t <= now);

// The parameter values a pinned point takes: the config's 20 bps fee, all of it to the vault, no fee or rent booked
// yet, the OTC desk never set, the genesis fields, and the naira rate accepted 259201 s before the call.
function dbOneCurrencyDeploymentParameters(env e) {
    require(ghostMvOneCurrencyGamma256 == 2000000000000000 && ghostMvOneCurrencyAlphaBps256 == 10000,
        "UNSAFE: only the client's 20 bps swap fee is checked, all of it to the vault");
    require(ghostMvOneCurrencyQU256 == 0 && ghostMvOneCurrencyBU256 == 0,
        "SCOPE: no fee or rent booked yet, as registration leaves them");
    require(ghostMvOneOtcPremiumLimit128 == 0 && ghostMvOneOtcPRev128 == 0,
        "SCOPE: the OTC desk never set, so no fill");
    require(ghostMvOneCurrencyProvision256 == 100000000000 && ghostMvOneCurrencyBuffer256 == 500000000000000000
        && ghostMvOneCurrencyPremium256 == 66450000000000000000
        && ghostMvOneCurrencyGenesisOr256 == 1329000000000000000000,
        "SCOPE: the deployment's genesis fields, which GenesisMath.construct and the registration's draw admit");
    // (config: config/ngn.config.toml zk_oracle.genesis_rate, -, zk_oracle.tau_stale, -)
    require(ghostOgCvlRate256[ghostMvOneCurrencyRateSource][ghostMvCurrencyIdOne] == 1329000000000000000000
        && ghostOgCvlAcceptedAt64[ghostMvOneCurrencyRateSource][ghostMvCurrencyIdOne] == 1794614400
        && ghostOgCvlTauStale64[ghostMvOneCurrencyRateSource][ghostMvCurrencyIdOne] == 259200
        && e.block.timestamp == 1794873601,
        "SCOPE: the rate accepted 259201 s before the call, past the client's 259200 s window");
}

// The registration's other configuration, each at what its writer admits: the three pool keys as ViFiFactory writes
// them, the legs, hooks and rate source apart, the theta floor, the OTC floors and a live currency's locked dollars.
function dbOneCurrencyRegistration(address usdc, address pm) {
    address ft = ghostMvOneCurrencyFt;
    address rt = ghostMvOneCurrencyRt;
    address rateSource = ghostMvOneCurrencyRateSource;
    address vpHook = ghostMvOneCurrencyVpammKeyHooks;
    address ssHook = ghostMvOneCurrencySsammKeyHooks;
    address varqHook = ghostMvOneCurrencyVarqKeyHooks;
    require(((ghostMvOneCurrencyVpammKeyCurrency0 == ft && ghostMvOneCurrencyVpammKeyCurrency1 == rt)
        || (ghostMvOneCurrencyVpammKeyCurrency0 == rt && ghostMvOneCurrencyVpammKeyCurrency1 == ft))
        && ghostMvOneCurrencyVpammKeyCurrency0 < ghostMvOneCurrencyVpammKeyCurrency1
        && ghostMvOneCurrencyFtIsCurrency0 == (ghostMvOneCurrencyVpammKeyCurrency0 == ft)
        && ghostMvOneCurrencyVpammKeyFee24 == 0
        && ghostMvOneCurrencyVpammKeyTickSpacing24 >= 1 && ghostMvOneCurrencyVpammKeyTickSpacing24 <= 32767,
        "SCOPE: the vpAMM key as the factory writes it: its legs sorted, no fee, a spacing v4 initializes");
    address rwaFiat = ghostMvOneCurrencyRwaFiat;
    require(((ghostMvOneCurrencySsammKeyCurrency0 == ft && ghostMvOneCurrencySsammKeyCurrency1 == rwaFiat)
        || (ghostMvOneCurrencySsammKeyCurrency0 == rwaFiat && ghostMvOneCurrencySsammKeyCurrency1 == ft))
        && ghostMvOneCurrencySsammKeyCurrency0 < ghostMvOneCurrencySsammKeyCurrency1
        && ghostMvOneCurrencySsammKeyFee24 == 0 && ghostMvOneCurrencySsammKeyTickSpacing24 == 1,
        "SCOPE: the ssAMM key as the factory writes it: the FT and the rwaFiat sorted, no fee, spacing 1");
    require(((ghostMvOneCurrencyVarqKeyCurrency0 == ft && ghostMvOneCurrencyVarqKeyCurrency1 == usdc)
        || (ghostMvOneCurrencyVarqKeyCurrency0 == usdc && ghostMvOneCurrencyVarqKeyCurrency1 == ft))
        && ghostMvOneCurrencyVarqKeyCurrency0 < ghostMvOneCurrencyVarqKeyCurrency1
        && ghostMvOneCurrencyVarqKeyFee24 == 0 && ghostMvOneCurrencyVarqKeyTickSpacing24 == 1,
        "SCOPE: the VARQ key as the factory writes it: the FT and the USDC sorted, no fee, spacing 1");
    require(!DB_CORE_LIBRARY(ft) && !DB_CORE_LIBRARY(rt) && !DB_CORE_LIBRARY(rateSource) && !DB_CORE_LIBRARY(vpHook)
        && !DB_CORE_LIBRARY(ssHook) && !DB_CORE_LIBRARY(varqHook),
        "SCOPE: the legs, hooks and rate source are contracts of their own, none of the core's libraries");
    require(rateSource != ft && rateSource != rt && rateSource != usdc && rateSource != pm && rateSource != vpHook
        && rateSource != ssHook && rateSource != varqHook,
        "SCOPE: the rate source is the gate, apart from the legs, the USDC, the PoolManager and the hooks");
    require(vpHook != ft && vpHook != rt && vpHook != ssHook && vpHook != varqHook && ssHook != ft && ssHook != rt
        && ssHook != varqHook && varqHook != ft && varqHook != rt && ft != pm && rt != pm,
        "SCOPE: the three hooks are three contracts apart from the legs, and the legs apart from the PoolManager");
    require(ghostMvOneThetaMinOf256 > 0, "SCOPE: a theta floor inside the core's positive range");
    require(!ghostMvOneCurrencyTerminated => ghostMvOneCurrencyLockedD256 == 0,
        "SCOPE: a live currency's locked dollars at zero, as registration writes them and only termination sets them");
    require(ghostMvOneOtcFloorZF128 <= 1000000000000000000 && ghostMvOneOtcFloorZR128 <= 1000000000000000000,
        "SCOPE: the OTC floors at most the whole genesis book");
}

// A hook the scene leaves as a free address, at the exact flags the factory demands of it (and so not zero).
function dbHookFlags(address hookAt, mathint flags) {
    require(DB_HOOK_FLAGS(hookAt) == flags, "SCOPE: a hook whose address bits are the flags the factory demands");
}

// The core's clock state as its writers leave it: times written from the block's time or cleared, the pause
// deadlines set from a block time or never, and the three retired slots no code writes.
function dbOneCurrencyClockState(env e) {
    mathint now = e.block.timestamp;
    require(DB_WRITTEN_AT(ghostMvOneThetaClockBreachedAt40, now) && DB_WRITTEN_AT(ghostMvOneThetaClockSince40, now)
        && DB_WRITTEN_AT(ghostMvOneThetaClockHeldSince40, now)
        && DB_WRITTEN_AT(ghostMvOneThetaClockPauseStartedAt40, now),
        "SCOPE: the theta clock's times at zero or at block times the chain has passed");
    require(DB_WRITTEN_AT(ghostMvOneCosignedAtOf256, now) && DB_WRITTEN_AT(ghostMvOneDefendWindowStartOf256, now),
        "SCOPE: the co-sign and defend-window times at zero or at block times the chain has passed");
    require((ghostMvOnePausedUntilOf256 == 0 || ghostMvOnePausedUntilOf256 >= DB_CHAIN_TIME_FLOOR())
        && (ghostMvPausedUntilOfZero256 == 0 || ghostMvPausedUntilOfZero256 >= DB_CHAIN_TIME_FLOOR())
        && (ghostMvPausedUntil256 == 0 || ghostMvPausedUntil256 >= DB_CHAIN_TIME_FLOOR()),
        "SCOPE: the pause deadlines never set, or set from a block time the chain has passed");
    require(ghostMvRetiredThetaBreachedAtOf256 == 0 && ghostMvPausedForOf256 == 0 && ghostMvPauseStartedAtOf256 == 0,
        "SCOPE: the retired slots, which no code writes");
}
