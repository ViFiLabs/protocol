// A registration's configuration at what each writer admits, for the point witnesses; not bound: the core's constructor
// values (grace, defend, pause windows, theta range, ramp), venue and ssAMM hook ones. UNSAT decides nothing.

using AirlockLib as _VqAirlockLib;
using AycLib as _VqAycLib;
using GuarantorLib as _VqGuarantorLib;
using MintLib as _VqMintLib;
using OtcLib as _VqOtcLib;
using TerminationLib as _VqTerminationLib;
using VARQLib as _VqVARQLib;
using WaterfallLib as _VqWaterfallLib;

// The core's external libraries. A leg the factory deploys, a hook it checks or a rate source it reads is never one.
definition VQ_CORE_LIBRARY(address a) returns bool =
    a == _VqAirlockLib || a == _VqAycLib || a == _VqGuarantorLib || a == _VqOtcLib || a == _VqTerminationLib
    || a == _VqMintLib || a == _VqVARQLib || a == _VqWaterfallLib;

// A hook's v4 permission flags are the low fourteen bits of its address (Hooks.ALL_HOOK_MASK).
definition VQ_HOOK_FLAGS(address hookAt) returns mathint = to_mathint(hookAt) % 16384;

// The flags the factory demands, bit for bit (ViFiFactory, Hooks): ssAMM 1<<13 | 1<<11 | 1<<9 | 1<<7 | 1<<3,
// VARQ 1<<13 | 1<<11 | 1<<7 | 1<<3, vpAMM 1<<13 | 1<<11 | 1<<7 | 1<<5 | 1<<3.
definition VQ_SSAMM_HOOK_FLAGS() returns mathint = 10888;
definition VQ_VARQ_HOOK_FLAGS() returns mathint = 10376;
definition VQ_VPAMM_HOOK_FLAGS() returns mathint = 10408;

// A block time the deployment's chain (Base, chain 8453, as the config names it) has passed: the first second of
// 2026 in UTC.
definition VQ_CHAIN_TIME_FLOOR() returns mathint = 1767225600;

// A clock field the core writes from the block's time or clears: zero, or a block time from the floor to now.
definition VQ_WRITTEN_AT(mathint t, mathint now) returns bool = t == 0 || (VQ_CHAIN_TIME_FLOOR() <= t && t <= now);

// The registration's configuration the paths read, at what each writer admits: the three pool keys, the legs, hooks,
// rate source, theta and OTC floors, a live currency's locked dollars at zero; not venue or ssAMM hook parameters.
function requireVARQHookLinkedMetaVifiRegistrationBounds(address usdc, address pm) {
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
    require(!VQ_CORE_LIBRARY(ft) && !VQ_CORE_LIBRARY(rt) && !VQ_CORE_LIBRARY(rateSource) && !VQ_CORE_LIBRARY(vpHook)
        && !VQ_CORE_LIBRARY(ssHook) && !VQ_CORE_LIBRARY(varqHook),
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
function requireVARQHookLinkedMetaVifiHookFlags(address hookAt, mathint flags) {
    require(VQ_HOOK_FLAGS(hookAt) == flags, "SCOPE: a hook whose address bits are the flags the factory demands");
}

// The core's clock state, as its writers leave it: theta clock, co-sign and defend-window times from the block's time
// or cleared, pause deadlines a block time plus a duration or never, and the three retired slots no code writes.
function requireVARQHookLinkedMetaVifiClockState(env e) {
    mathint now = e.block.timestamp;
    require(VQ_WRITTEN_AT(ghostMvOneThetaClockBreachedAt40, now) && VQ_WRITTEN_AT(ghostMvOneThetaClockSince40, now)
        && VQ_WRITTEN_AT(ghostMvOneThetaClockHeldSince40, now)
        && VQ_WRITTEN_AT(ghostMvOneThetaClockPauseStartedAt40, now),
        "SCOPE: the theta clock's times at zero or at block times the chain has passed");
    require(VQ_WRITTEN_AT(ghostMvOneCosignedAtOf256, now) && VQ_WRITTEN_AT(ghostMvOneDefendWindowStartOf256, now),
        "SCOPE: the co-sign and defend-window times at zero or at block times the chain has passed");
    require((ghostMvOnePausedUntilOf256 == 0 || ghostMvOnePausedUntilOf256 >= VQ_CHAIN_TIME_FLOOR())
        && (ghostMvPausedUntilOfZero256 == 0 || ghostMvPausedUntilOfZero256 >= VQ_CHAIN_TIME_FLOOR())
        && (ghostMvPausedUntil256 == 0 || ghostMvPausedUntil256 >= VQ_CHAIN_TIME_FLOOR()),
        "SCOPE: the pause deadlines never set, or set from a block time the chain has passed");
    require(ghostMvRetiredThetaBreachedAtOf256 == 0 && ghostMvPausedForOf256 == 0 && ghostMvPauseStartedAtOf256 == 0,
        "SCOPE: the retired slots, which no code writes");
}
