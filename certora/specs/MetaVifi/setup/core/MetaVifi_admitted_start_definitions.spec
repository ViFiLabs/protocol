// The core scene's admitted start as the code holds it. Own file: the core's admitted runs share it.

import "../venues/MetaVifi_venue_gas_caps_admitted_definitions.spec";

using AirlockLib as _MvStartAirlockLib;
using AycLib as _MvStartAycLib;
using GuarantorLib as _MvStartGuarantorLib;
using MintLib as _MvStartMintLib;
using OtcLib as _MvStartOtcLib;
using TerminationLib as _MvStartTerminationLib;
using VARQLib as _MvStartVARQLib;
using WaterfallLib as _MvStartWaterfallLib;

// The core's eight external libraries.
definition MV_START_CORE_LIBRARY(address a) returns bool =
    a == _MvStartAirlockLib || a == _MvStartAycLib || a == _MvStartGuarantorLib || a == _MvStartMintLib
    || a == _MvStartOtcLib || a == _MvStartTerminationLib || a == _MvStartVARQLib || a == _MvStartWaterfallLib;

// AycLib's AYC_MAX_VENUES, and the reserve's ceiling: five venues' rounding bounds of one unit, less the dust of one.
definition MV_START_MAX_VENUES_CVL() returns mathint = 5;
definition MV_START_RESERVE_MAX_CVL() returns mathint = 4;

// The fixed listing's bounds no invariant states: the list's length, a listed stand-in's gas caps and the
// rounding reserve, the one rounding book the core's liquidity and mark read.
function requireMvStartListingBounds() {
    require(ghostMvAycVenuesLength <= MV_START_MAX_VENUES_CVL(),
        "SAFE: listAdapter refuses a sixth venue, and only delistAdapter pops one");
    if (ghostMvAycListed[_AycVenueA]) {
        requireMvVenueGasCapsAsListed(_AycVenueA);
    }
    if (ghostMvAycListed[_AycVenueB]) {
        requireMvVenueGasCapsAsListed(_AycVenueB);
    }
    require(currentContract.ayc.roundingReserve <= MV_START_RESERVE_MAX_CVL(),
        "SAFE: deployIdle sets the reserve only to the funded bounds' sum less the dust: five bounds of 1, less 1");
}

// The venue list and its rows as listAdapter, delistAdapter, the cap steps and the mark write them.
function requireMvStartVenueList(env e) {
    requireInvariant listVenuesAreListed(e);
    requireInvariant listedVenueInList(e);
    requireInvariant venueListUnique(e);
    requireInvariant closedVenueStaysListed(e);
    requireInvariant closedVenueHasNoCap(e);
    requireInvariant unlistedVenueHasNoCap(e);
    requireInvariant unlistedVenueHasNoGainCeiling(e);
    requireInvariant unlistedVenueHasNoMaxAge(e);
    requireInvariant unlistedVenueHasNoFreezeWindow(e);
    requireInvariant unlistedVenueNotSilent(e);
    requireInvariant unlistedVenueHasNoWatermark(e);
    requireInvariant listedVenueMaxAgeAtLeastOneDay(e);
    requireInvariant listedVenueMaxAgeAtMostThirtyDays(e);
    requireInvariant listedVenueGainCeilingAtMostWhole(e);
    requireInvariant listedVenueFreezeWithinLongestPause(e);
    requireInvariant pauseMaxWithinOneWeek();
    requireInvariant venueSilenceNotAfterNow(e);
    requireInvariant listedVenueRaiseStampAboveEnvFloor(e);
    requireInvariant venueRaiseStampNotAfterNow(e);
    requireInvariant listedVenueImpliesExemptionSpent(e);
    requireInvariant rampInitialCapPositive(e);
    requireInvariant rampInitialCapWithinCompiledMaximum(e);
    requireInvariant rampStepPositive(e);
    requireInvariant rampStepWithinCompiledMaximum(e);
    requireInvariant rampCeilingAtLeastInitialCap(e);
    requireInvariant rampCeilingWithinCompiledMaximum(e);
    requireInvariant rampWindowAtLeastOneDay(e);
    requireInvariant deprecatedAdapterUnset(e);
}

// The currency books as registration, the functions, terminate and the mark write them.
function requireMvStartBooks(env e) {
    requireInvariant listedCurrencyRegistered(e);
    requireInvariant registeredCurrencyListed(e);
    requireInvariant registeredCurrencyHasThetaFloor(e);
    requireInvariant terminatedHasLockedRate(e);
    requireInvariant lockedRateImpliesTerminated(e);
    requireInvariant terminatedHasNoParkedRedemption(e);
    requireInvariant terminatedHasNoHub(e);
    requireInvariant terminatedHasNoVaultFees(e);
    requireInvariant redemptionSupplyIsPositionPlusParked(e);
    requireInvariant reservationWithinFloat(e);
}

// v4's hook address flags: the low 14 bits, and the four the factory's vpammHook carries (beforeInitialize,
// beforeAddLiquidity, beforeSwap, beforeDonate).
definition MV_START_HOOK_MASK_CVL() returns mathint = 2^14;
definition MV_START_VPAMM_HOOK_FLAGS_CVL() returns mathint = 2^13 + 2^11 + 2^7 + 2^5;

// The one currency's vpAMM key as registration writes it and nothing rewrites: the fiat and redemption tokens
// sorted, the fiat token's side, a spacing v4 initializes, no pool fee, and the hook the factory names.
function requireMvStartVpammKeyAsBuilt() {
    address ft = ghostMvOneCurrencyFt;
    address rt = ghostMvOneCurrencyRt;
    require(ft != 0 => ft != _MetaVifi && rt != _MetaVifi && !MV_START_CORE_LIBRARY(ft) && !MV_START_CORE_LIBRARY(rt),
        "TRUSTED: the factory deploys both tokens anew for the currency, so neither is the core or its libraries");
    require(ft != 0 => to_mathint(ft) > 255 && to_mathint(rt) > 255,
        "TRUSTED: the factory deploys both tokens anew, so neither sits at a precompile's address");
    require(ft != 0 => ((ghostMvOneCurrencyVpammKeyCurrency0 == ft && ghostMvOneCurrencyVpammKeyCurrency1 == rt)
            || (ghostMvOneCurrencyVpammKeyCurrency0 == rt && ghostMvOneCurrencyVpammKeyCurrency1 == ft))
        && ghostMvOneCurrencyVpammKeyCurrency0 < ghostMvOneCurrencyVpammKeyCurrency1
        && ghostMvOneCurrencyFtIsCurrency0 == (ghostMvOneCurrencyVpammKeyCurrency0 == ft),
        "SAFE: the core's key check refuses legs other than the two tokens sorted, or a wrong side for the fiat token");
    require(ft != 0 => ghostMvOneCurrencyVpammKeyTickSpacing24 >= 1 && ghostMvOneCurrencyVpammKeyTickSpacing24 <= 32767,
        "TRUSTED: the factory initializes the pool before it registers, and v4 refuses a spacing outside 1 to 32767");
    require(ft != 0 => ghostMvOneCurrencyVpammKeyFee24 == 0,
        "TRUSTED: the factory refuses a vpAMM fee other than zero and keys the pool with that fee");
    require(ft != 0
        => to_mathint(ghostMvOneCurrencyVpammKeyHooks) % MV_START_HOOK_MASK_CVL() == MV_START_VPAMM_HOOK_FLAGS_CVL(),
        "TRUSTED: the core takes only the factory's vpAMM hook, whose constructor checks exactly these flags");
}

// The core's USDC is a constructor input the code takes as given; the scene's token model answers it, and a
// precompile or one of the core's libraries is no token a deployment wires.
function requireMvStartUsdcAsWired() {
    address usdc = _MetaVifi.usdc();
    require(to_mathint(usdc) > 255 && !MV_START_CORE_LIBRARY(usdc),
        "TRUSTED: the deployment wires the core's USDC to a token contract, which the scene's token model answers");
}

// A stand-in's own counters, its state index and its call counts, step by one per call from zero without a check;
// a start near 2^256 would wrap them, which no venue's run reaches. No code of the core reads them.
function requireMvStartStandInCounters() {
    require(_AycVenueA.stateCount() < 2^128 && _AycVenueB.stateCount() < 2^128,
        "SAFE: a stand-in's state index counts its moves from zero");
    require(_AycVenueA.depositCalls() < 2^128 && _AycVenueB.depositCalls() < 2^128
        && _AycVenueA.withdrawCalls() < 2^128 && _AycVenueB.withdrawCalls() < 2^128,
        "SAFE: a stand-in counts its own calls from zero");
}

// The core's start: the list, the listing's bounds, the books, the vpAMM key, the USDC's wiring and the stand-ins'
// counters.
function requireMvAdmittedStart(env e) {
    requireMvStartVenueList(e);
    requireMvStartListingBounds();
    requireMvStartBooks(e);
    requireMvStartVpammKeyAsBuilt();
    requireMvStartUsdcAsWired();
    requireMvStartStandInCounters();
}

// The custody relation of the valid state, which the start leaves out: the core's USDC and both marks cover the
// float, the purse and the currency's USDC books. Only the run files that name it call it.
function requireMvCustodyAsUndecided() {
    require(ghostERC20Balances128[_MetaVifi.usdc()][_MetaVifi]
            + ghostMvAycMarked256[ghostMvVenueOne] + ghostMvAycMarked256[ghostMvVenueTwo]
        >= ghostMvAU256 + ghostMvTU256 + MV_REGISTERED_USDC_BOOKS(),
        "UNSAFE: the core's USDC and both marks cover its float, purse and USDC books; the valid state leaves it open");
}
