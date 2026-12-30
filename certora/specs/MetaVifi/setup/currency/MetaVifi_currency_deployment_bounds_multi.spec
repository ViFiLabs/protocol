// The keyed twin of the one-currency deployment bounds, for scenes that list the registry by id, without the oracle's
// rate and clock. Not bound: the core's constructor-set values (grace, defend and pause windows, theta range, ramp),
// the venues' parameters and the ssAMM hook's own. Only adds requires; UNSAT decides nothing.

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

// The pin table's parameter values for the currency at id: the config's 20 bps fee, all of it to the vault, no fee or
// rent booked yet, the OTC desk never set, and the genesis fields (as dbOneCurrencyDeploymentParameters).
function dbCurrencyDeploymentParametersOf(bytes32 id) {
    require(ghostMvCurrencyGamma256[id] == 2000000000000000 && ghostMvCurrencyAlphaBps256[id] == 10000,
        "UNSAFE: only the client's 20 bps swap fee is checked, all of it to the vault");
    require(ghostMvCurrencyQU256[id] == 0 && ghostMvCurrencyBU256[id] == 0,
        "SCOPE: no fee or rent booked yet, as registration leaves them");
    require(ghostMvOtcPremiumLimit128[id] == 0 && ghostMvOtcPRev128[id] == 0,
        "SCOPE: the OTC desk never set, so no fill");
    require(ghostMvCurrencyProvision256[id] == 100000000000 && ghostMvCurrencyBuffer256[id] == 500000000000000000
        && ghostMvCurrencyPremium256[id] == 66450000000000000000
        && ghostMvCurrencyGenesisOr256[id] == 1329000000000000000000,
        "SCOPE: the deployment's genesis fields, which GenesisMath.construct and the registration's draw admit");
}

// The registration's other configuration for the currency at id, as dbOneCurrencyRegistration: the pool keys as the
// factory writes them, legs, hooks and rate source apart, a positive theta floor, OTC floors within the genesis book.
function dbCurrencyRegistrationOf(bytes32 id, address usdc, address pm) {
    address ft = ghostMvCurrencyFt[id];
    address rt = ghostMvCurrencyRt[id];
    address rwaFiat = ghostMvCurrencyRwaFiat[id];
    address rateSource = ghostMvCurrencyRateSource[id];
    address vpHook = ghostMvCurrencyVpammKeyHooks[id];
    address ssHook = ghostMvCurrencySsammKeyHooks[id];
    address varqHook = ghostMvCurrencyVarqKeyHooks[id];
    require(((ghostMvCurrencyVpammKeyCurrency0[id] == ft && ghostMvCurrencyVpammKeyCurrency1[id] == rt)
        || (ghostMvCurrencyVpammKeyCurrency0[id] == rt && ghostMvCurrencyVpammKeyCurrency1[id] == ft))
        && ghostMvCurrencyVpammKeyCurrency0[id] < ghostMvCurrencyVpammKeyCurrency1[id]
        && ghostMvCurrencyFtIsCurrency0[id] == (ghostMvCurrencyVpammKeyCurrency0[id] == ft)
        && ghostMvCurrencyVpammKeyFee24[id] == 0
        && ghostMvCurrencyVpammKeyTickSpacing24[id] >= 1 && ghostMvCurrencyVpammKeyTickSpacing24[id] <= 32767,
        "SCOPE: the vpAMM key as the factory writes it: its legs sorted, no fee, a spacing v4 initializes");
    require(((ghostMvCurrencySsammKeyCurrency0[id] == ft && ghostMvCurrencySsammKeyCurrency1[id] == rwaFiat)
        || (ghostMvCurrencySsammKeyCurrency0[id] == rwaFiat && ghostMvCurrencySsammKeyCurrency1[id] == ft))
        && ghostMvCurrencySsammKeyCurrency0[id] < ghostMvCurrencySsammKeyCurrency1[id]
        && ghostMvCurrencySsammKeyFee24[id] == 0 && ghostMvCurrencySsammKeyTickSpacing24[id] == 1,
        "SCOPE: the ssAMM key as the factory writes it: the FT and the rwaFiat sorted, no fee, spacing 1");
    require(((ghostMvCurrencyVarqKeyCurrency0[id] == ft && ghostMvCurrencyVarqKeyCurrency1[id] == usdc)
        || (ghostMvCurrencyVarqKeyCurrency0[id] == usdc && ghostMvCurrencyVarqKeyCurrency1[id] == ft))
        && ghostMvCurrencyVarqKeyCurrency0[id] < ghostMvCurrencyVarqKeyCurrency1[id]
        && ghostMvCurrencyVarqKeyFee24[id] == 0 && ghostMvCurrencyVarqKeyTickSpacing24[id] == 1,
        "SCOPE: the VARQ key as the factory writes it: the FT and the USDC sorted, no fee, spacing 1");
    require(DB_HOOK_FLAGS(vpHook) == DB_VPAMM_HOOK_FLAGS() && DB_HOOK_FLAGS(ssHook) == DB_SSAMM_HOOK_FLAGS()
        && DB_HOOK_FLAGS(varqHook) == DB_VARQ_HOOK_FLAGS(),
        "SCOPE: the three hooks, free addresses in this layer, at the flags the factory demands of each");
    require(!DB_CORE_LIBRARY(ft) && !DB_CORE_LIBRARY(rt) && !DB_CORE_LIBRARY(rateSource) && !DB_CORE_LIBRARY(vpHook)
        && !DB_CORE_LIBRARY(ssHook) && !DB_CORE_LIBRARY(varqHook),
        "SCOPE: the legs, hooks and rate source are contracts of their own, none of the core's libraries");
    require(rateSource != ft && rateSource != rt && rateSource != usdc && rateSource != pm && rateSource != vpHook
        && rateSource != ssHook && rateSource != varqHook,
        "SCOPE: the rate source is the gate, apart from the legs, the USDC, the PoolManager and the hooks");
    require(ft != rt && ft != usdc && rt != usdc && rwaFiat != ft && rwaFiat != rt,
        "SCOPE: the legs fresh, apart from each other, the USDC and the rwaFiat");
    require(vpHook != ft && vpHook != rt && vpHook != ssHook && vpHook != varqHook && ssHook != ft && ssHook != rt
        && ssHook != varqHook && varqHook != ft && varqHook != rt && ft != pm && rt != pm,
        "SCOPE: the three hooks are three contracts apart from the legs, and the legs apart from the PoolManager");
    require(ghostMvThetaMinOf256[id] > 0, "SCOPE: a theta floor inside the core's positive range");
    require(!ghostMvCurrencyTerminated[id] => ghostMvCurrencyLockedD256[id] == 0,
        "SCOPE: a live currency's locked dollars at zero, as registration writes them and only termination sets them");
    require(ghostMvOtcFloorZF128[id] <= 1000000000000000000 && ghostMvOtcFloorZR128[id] <= 1000000000000000000,
        "SCOPE: the OTC floors at most the whole genesis book");
}

// The core's clock state for the currency at id and the core's own, as dbOneCurrencyClockState.
function dbCurrencyClockStateOf(env e, bytes32 id) {
    mathint now = e.block.timestamp;
    require(DB_WRITTEN_AT(ghostMvThetaClockBreachedAt40[id], now) && DB_WRITTEN_AT(ghostMvThetaClockSince40[id], now)
        && DB_WRITTEN_AT(ghostMvThetaClockHeldSince40[id], now)
        && DB_WRITTEN_AT(ghostMvThetaClockPauseStartedAt40[id], now),
        "SCOPE: the theta clock's times at zero or at block times the chain has passed");
    require(DB_WRITTEN_AT(ghostMvCosignedAtOf256[id], now) && DB_WRITTEN_AT(ghostMvDefendWindowStartOf256[id], now),
        "SCOPE: the co-sign and defend-window times at zero or at block times the chain has passed");
    require((ghostMvPausedUntilOf256[id] == 0 || ghostMvPausedUntilOf256[id] >= DB_CHAIN_TIME_FLOOR())
        && (ghostMvPausedUntilOfZero256 == 0 || ghostMvPausedUntilOfZero256 >= DB_CHAIN_TIME_FLOOR())
        && (ghostMvPausedUntil256 == 0 || ghostMvPausedUntil256 >= DB_CHAIN_TIME_FLOOR()),
        "SCOPE: the pause deadlines never set, or set from a block time the chain has passed");
    require(ghostMvRetiredThetaBreachedAtOf256 == 0 && ghostMvPausedForOf256 == 0 && ghostMvPauseStartedAtOf256 == 0,
        "SCOPE: the retired slots, which no code writes");
}
