// A core with 450,000 USDC and the two venues on the client's settings, thirty days after both were listed.

import "MetaVifi_ayc_cap_slice_read_dispatch.spec";

using AirlockLib as _StepRefusalAirlockLib;
using AycLib as _StepRefusalAycLib;
using GuarantorLib as _StepRefusalGuarantorLib;
using MintLib as _StepRefusalMintLib;
using OtcLib as _StepRefusalOtcLib;
using TerminationLib as _StepRefusalTerminationLib;
using VARQLib as _StepRefusalVARQLib;
using WaterfallLib as _StepRefusalWaterfallLib;

// The block of both calls, and the block both venues were listed in, thirty days before it.
definition MV_STEP_REFUSAL_NOW() returns mathint = 1798329600;
definition MV_STEP_REFUSAL_LISTED_AT() returns mathint = 1795737600;

// The core counts 450,000 USDC, 149,250 idle and 300,750 in the first venue, a deposit of 300,000 and its interest.
definition MV_STEP_REFUSAL_IDLE() returns mathint = 149250000000;
definition MV_STEP_REFUSAL_PRINCIPAL() returns uint256 = 300000000000;
definition MV_STEP_REFUSAL_VALUE() returns uint256 = 300750000000;

// The second venue's cap, 20,000 USDC, and the two caps asked for: 37,500 USDC more, and 22,500 USDC more.
definition MV_STEP_REFUSAL_OLD_CAP() returns uint256 = 20000000000;
definition MV_STEP_REFUSAL_CAP_PAST_THE_STEP() returns uint256 = 57500000000;
definition MV_STEP_REFUSAL_CAP_AT_THE_STEP() returns uint256 = 42500000000;

persistent ghost mapping(address => bool) ghostStepRefusalListed;

hook Sload bool val _AycSlice.ayc.listed[KEY address venue] {
    require(ghostStepRefusalListed[venue] == val, "SAFE: binds the read to the venue's listed flag");
}

persistent ghost mapping(address => bool) ghostStepRefusalClosed;

hook Sload bool val _AycSlice.ayc.closed[KEY address venue] {
    require(ghostStepRefusalClosed[venue] == val, "SAFE: binds the read to the venue's closed flag");
}

hook Sstore _AycSlice.ayc.closed[KEY address venue] bool val {
    ghostStepRefusalClosed[venue] = val;
}

persistent ghost mapping(address => uint256) ghostStepRefusalCapRaisedAt;

hook Sload uint256 val _AycSlice.ayc.capRaisedAt[KEY address venue] {
    require(ghostStepRefusalCapRaisedAt[venue] == val, "SAFE: binds the read to the venue's raise clock");
}

hook Sstore _AycSlice.ayc.capRaisedAt[KEY address venue] uint256 val {
    ghostStepRefusalCapRaisedAt[venue] = val;
}

persistent ghost mapping(address => uint256) ghostStepRefusalMaxAge;

hook Sload uint256 val _AycSlice.ayc.params[KEY address venue].maxAge {
    require(ghostStepRefusalMaxAge[venue] == val, "SAFE: binds the read to the venue's longest price age");
}

persistent ghost mapping(address => uint256) ghostStepRefusalReadGas;

hook Sload uint256 val _AycSlice.ayc.params[KEY address venue].readGas {
    require(ghostStepRefusalReadGas[venue] == val, "SAFE: binds the read to the venue's read gas");
}

hook Sstore _AycSlice.ayc.params[KEY address venue].readGas uint256 val {
    ghostStepRefusalReadGas[venue] = val;
}

persistent ghost mapping(address => uint256) ghostStepRefusalWriteGas;

hook Sload uint256 val _AycSlice.ayc.params[KEY address venue].writeGas {
    require(ghostStepRefusalWriteGas[venue] == val, "SAFE: binds the read to the venue's withdrawal gas");
}

hook Sstore _AycSlice.ayc.params[KEY address venue].writeGas uint256 val {
    ghostStepRefusalWriteGas[venue] = val;
}

persistent ghost uint256 ghostStepRefusalInitialBps;

hook Sload uint256 val _AycSlice.ayc.ramp.initialBps {
    require(ghostStepRefusalInitialBps == val, "SAFE: binds the read to the ramp's share at a listing");
}

persistent ghost uint256 ghostStepRefusalWindow;

hook Sload uint256 val _AycSlice.ayc.ramp.window {
    require(ghostStepRefusalWindow == val, "SAFE: binds the read to the ramp's time between two raises");
}

// The core's eight external libraries, which AycLib brings into the scene with the core's code.
definition MV_STEP_REFUSAL_LIBRARY(address a) returns bool =
    a == _StepRefusalAirlockLib || a == _StepRefusalAycLib || a == _StepRefusalGuarantorLib
    || a == _StepRefusalMintLib || a == _StepRefusalOtcLib || a == _StepRefusalTerminationLib
    || a == _StepRefusalVARQLib || a == _StepRefusalWaterfallLib;

// Every contract of the scene at an address of its own, and a caller that is none of them.
function mvStepRefusalAddresses(env e) {
    address usdc = _AycSlice.usdcTokenOf();
    require(to_mathint(usdc) > 65535 && to_mathint(_AycSlice) > 65535 && to_mathint(_AycVenueA) > 65535
        && to_mathint(_AycVenueB) > 65535 && to_mathint(e.msg.sender) > 65535,
        "SCOPE: the USDC, the core, the two venues and the caller are no precompile");
    require(to_mathint(_StepRefusalAirlockLib) > 65535 && to_mathint(_StepRefusalAycLib) > 65535
        && to_mathint(_StepRefusalGuarantorLib) > 65535 && to_mathint(_StepRefusalMintLib) > 65535
        && to_mathint(_StepRefusalOtcLib) > 65535 && to_mathint(_StepRefusalTerminationLib) > 65535
        && to_mathint(_StepRefusalVARQLib) > 65535 && to_mathint(_StepRefusalWaterfallLib) > 65535,
        "SCOPE: the core's libraries are no precompile");
    require(!MV_STEP_REFUSAL_LIBRARY(usdc) && !MV_STEP_REFUSAL_LIBRARY(_AycSlice)
        && !MV_STEP_REFUSAL_LIBRARY(_AycVenueA) && !MV_STEP_REFUSAL_LIBRARY(_AycVenueB)
        && !MV_STEP_REFUSAL_LIBRARY(e.msg.sender),
        "SCOPE: the USDC, the core, the two venues and the caller are none of the core's libraries");
    require(e.msg.sender != usdc && e.msg.sender != _AycSlice && e.msg.sender != _AycVenueA
        && e.msg.sender != _AycVenueB, "SCOPE: the caller is an account of its own");
}

// The ramp and the two rows as the deployment's config sets them, Morpho Prime listed first and sUSDS second.
function mvStepRefusalSettings() {
    require(mvAycCapSliceListsTheTwoStandIns() && ghostStepRefusalListed[_AycVenueA]
        && ghostStepRefusalListed[_AycVenueB] && !ghostStepRefusalClosed[_AycVenueA]
        && !ghostStepRefusalClosed[_AycVenueB], "SCOPE: two venues, both listed and open");
    // (config: config.toml ayc.ramp.initial_bps, ayc.ramp.step_bps, ayc.ramp.ceiling_bps, ayc.ramp.window)
    require(ghostStepRefusalInitialBps == 500 && _AycSlice.rampStepBps() == 500
        && _AycSlice.rampCeilingBps() == 4000 && ghostStepRefusalWindow == 604800,
        "SCOPE: 5% of the AUM at a listing and in one step, 40% in all, and seven days between two raises");
    // (config: config.toml ayc.max_age, ayc.exposure_cap)
    require(ghostStepRefusalMaxAge[_AycVenueA] == 2592000
        && _AycSlice.exposureCapOf(_AycVenueA) == 500000000000,
        "SCOPE: the first venue's price age of 30 days and cap of 500,000 USDC, as the deployment lists it");
    // (config: config.toml ayc.listing.8453.0x5875eee11cf8398102fdad704c9e96607675467a.max_age, -)
    require(ghostStepRefusalMaxAge[_AycVenueB] == 2592000
        && _AycSlice.exposureCapOf(_AycVenueB) == MV_STEP_REFUSAL_OLD_CAP(),
        "SCOPE: a price age of 30 days for sUSDS, and the cap of 20,000 USDC a second venue gets at 400,000 USDC");
    // (config: config.toml ayc.gas.8453.0xbeef0e0834849acc03f0089f01f4f1eeb06873c9.read_gas)
    require(ghostStepRefusalReadGas[_AycVenueA] == 280000
        // (config: config.toml ayc.gas.8453.0xbeef0e0834849acc03f0089f01f4f1eeb06873c9.write_gas)
        && ghostStepRefusalWriteGas[_AycVenueA] == 690000
        // (config: config.toml ayc.gas.8453.0x5875eee11cf8398102fdad704c9e96607675467a.read_gas)
        && ghostStepRefusalReadGas[_AycVenueB] == 70000
        // (config: config.toml ayc.gas.8453.0x5875eee11cf8398102fdad704c9e96607675467a.write_gas)
        && ghostStepRefusalWriteGas[_AycVenueB] == 260000,
        "SCOPE: the gas caps of the two venues as the deployment's config sets them");
}

// One block, thirty days after the listings, so the seven days before a raise are over.
function mvStepRefusalClock(env e) {
    require(to_mathint(e.block.timestamp) == MV_STEP_REFUSAL_NOW() && e.msg.value == 0,
        "SCOPE: a present-day block, and no ether sent");
    require(to_mathint(ghostStepRefusalCapRaisedAt[_AycVenueA]) == MV_STEP_REFUSAL_LISTED_AT()
        && to_mathint(ghostStepRefusalCapRaisedAt[_AycVenueB]) == MV_STEP_REFUSAL_LISTED_AT(),
        "SCOPE: both venues listed thirty days ago, and neither cap raised since");
}

// The core's idle USDC, counted with every other holder against the supply.
function mvStepRefusalIdleUsdc() {
    address usdc = _AycSlice.usdcTokenOf();
    require(ghostErc20AccountsValues[usdc][0] == _AycSlice, "SCOPE: the core is one of the USDC's counted holders");
    require(ghostERC20Balances128[usdc][_AycSlice] == MV_STEP_REFUSAL_IDLE(), "SCOPE: 149,250 USDC idle in the core");
    require(ghostERC20Balances128[usdc][_AycVenueA] == 0 && ghostERC20Balances128[usdc][_AycVenueB] == 0,
        "SCOPE: neither adapter holds USDC itself: it passes a deposit on to its venue");
    require(ghostERC20TotalSupply256[usdc] == 4000000000000000 && ghostERC20Decimals8[usdc] == 6,
        "SCOPE: a supply of 4,000,000,000 USDC, a round figure, in six decimals");
}

// The first venue holds the deposit and its interest, booked by a mark in this block; the second is still empty.
function mvStepRefusalVenues() {
    require(_AycSlice.markedOf(_AycVenueA) == MV_STEP_REFUSAL_VALUE() && _AycSlice.markedOf(_AycVenueB) == 0,
        "SCOPE: the first venue booked at its worth, nothing booked for the second");
    require(_AycVenueA.stateCount() == 0 && !_AycVenueA.refusesValuationAt(0)
        && !_AycVenueA.refusesPriceUpdatedAtAt(0) && !_AycVenueA.refusesPrincipalAt(0)
        && _AycVenueB.stateCount() == 0 && !_AycVenueB.refusesValuationAt(0)
        && !_AycVenueB.refusesPriceUpdatedAtAt(0) && !_AycVenueB.refusesPrincipalAt(0),
        "SCOPE: neither venue refuses a read");
    require(_AycVenueA.principalAt(0) == MV_STEP_REFUSAL_PRINCIPAL()
        && _AycVenueA.valuationAt(0) == MV_STEP_REFUSAL_VALUE()
        && to_mathint(_AycVenueA.priceUpdatedAtAt(0)) == MV_STEP_REFUSAL_NOW(),
        "SCOPE: 300,000 USDC deposited and 750 USDC of interest, at a price of this block");
    require(_AycVenueB.principalAt(0) == 0 && _AycVenueB.valuationAt(0) == 0
        && to_mathint(_AycVenueB.priceUpdatedAtAt(0)) == MV_STEP_REFUSAL_NOW() - 172800,
        "SCOPE: nothing deposited in sUSDS yet, and its last relay two days old");
}

function setupMvStepRefusal(env e) {
    setupMvAycCapSlice(e);
    mvStepRefusalAddresses(e);
    mvStepRefusalSettings();
    mvStepRefusalClock(e);
    mvStepRefusalIdleUsdc();
    mvStepRefusalVenues();
}
