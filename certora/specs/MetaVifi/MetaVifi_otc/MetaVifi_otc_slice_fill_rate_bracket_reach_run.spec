// A forward fill can fill on the fill rate bracket runner's setup. Own file: that reach there, the bracket repeated.

import "MetaVifi_otc_slice_fill_rate_bracket_run.spec";
import "../setup/otc/MetaVifi_otc_slice_definitions_same_block_trip_point.spec";

using AirlockLib as _FillAirlockLib;
using AycLib as _FillAycLib;
using GuarantorLib as _FillGuarantorLib;
using MintLib as _FillMintLib;
using TerminationLib as _FillTerminationLib;
using VARQLib as _FillVARQLib;
using WaterfallLib as _FillWaterfallLib;

// The core's external libraries but the desk's own, which the start already keeps apart.
definition MV_FILL_OTHER_LIBRARY(address a) returns bool =
    a == _FillAirlockLib || a == _FillAycLib || a == _FillGuarantorLib || a == _FillMintLib
    || a == _FillTerminationLib || a == _FillVARQLib || a == _FillWaterfallLib;

// The start's six neighbours and the caller, none of them a library of the core; the caller an address of its own.
function mvFillPartiesApartFromTheLibraries(env e, bytes32 ccy) {
    address pm = _OtcSlice.poolManagerOf();
    address ft = _OtcSlice.fiatTokenOf(ccy);
    address rt = _OtcSlice.redemptionTokenOf(ccy);
    address gate = _OtcSlice.rateSourceOf(ccy);
    address vpHook = _OtcSlice.currencies[ccy].vpammKey.hooks;
    address ssHook = _OtcSlice.ssammHookOf(ccy);
    address caller = e.msg.sender;
    require(to_mathint(_OtcSlice) > 65535 && to_mathint(_MvTripOtcLib) > 65535
        && to_mathint(_FillAirlockLib) > 65535 && to_mathint(_FillAycLib) > 65535
        && to_mathint(_FillGuarantorLib) > 65535 && to_mathint(_FillMintLib) > 65535
        && to_mathint(_FillTerminationLib) > 65535 && to_mathint(_FillVARQLib) > 65535
        && to_mathint(_FillWaterfallLib) > 65535,
        "SCOPE: the core and its eight libraries above the precompiles' addresses");
    require(!MV_FILL_OTHER_LIBRARY(pm) && !MV_FILL_OTHER_LIBRARY(ft) && !MV_FILL_OTHER_LIBRARY(rt)
        && !MV_FILL_OTHER_LIBRARY(gate) && !MV_FILL_OTHER_LIBRARY(vpHook) && !MV_FILL_OTHER_LIBRARY(ssHook),
        "SCOPE: no token, hook or neighbour of the core is one of its libraries");
    require(MV_DESK_TRIP_OWN_ADDRESS(caller) && !MV_FILL_OTHER_LIBRARY(caller) && caller != pm && caller != ft
        && caller != rt && caller != gate && caller != vpHook && caller != ssHook,
        "SCOPE: the caller is an outsider, apart from the core, its libraries and its neighbours");
}

// --- reachability ---

// MV-RC-239: a forward fill can fill in the setup that checks its FT per net dollar.
// NOTE: The imported fill rate rule asserts under filled > 0; this reach shows that guard true on the same setup.
// NOTE: The clip is free here, so the rule asks for the whole fill, which the code's own clip gives at this start.
// UNSAFE: one currency just after its registration and one 1,000 USDC purchase; we lose other starts
rule rcMvAForwardFillCanFillWithTheClipFreeAndTheMulDivBracketed(env e, bytes32 ccy) {
    setupMvDeskSameBlockTrip(e, ccy);
    mvFillPartiesApartFromTheLibraries(e, ccy);

    uint256 filled;
    uint256 ftOut;
    filled, ftOut = _OtcSlice.tryForward(e, ccy, 1000000000);

    satisfy(filled > 0 && to_mathint(filled) == MV_DESK_TRIP_USDC_IN() && to_mathint(ftOut) == MV_DESK_TRIP_FIAT(),
        "a forward fill of 1,000 USDC fills whole on the light form's setup");
}

// PROVER: the same integer as the floor's mulDivRoundingCVL, bracketed by products instead of / and %
override function mulDivRoundingCVL(mathint numerator, mathint multiplier, mathint denominator, bool roundingUp)
    returns uint256
{
    ghostMathHits = ghostMathHits + 1;
    if (denominator == 0) {
        revert("mulDiv divides by zero");
    }
    mathint product = numerator * multiplier;
    // the quotient past 256 bits reverts, as the library does
    if (roundingUp ? product > max_uint256 * denominator : product >= (max_uint256 + 1) * denominator) {
        revert("mulDiv overflows 256 bits");
    }
    uint256 result;
    require(roundingUp
        ? (result * denominator >= product && (result - 1) * denominator < product)
        : (result * denominator <= product && (result + 1) * denominator > product),
        "SAFE: binds the quotient, the one integer the two products bracket");
    return result;
}
