// The AYC cap slice's admitted start as AycLib's writers leave it. Own file: the scene's admitted runs share it.

import "MetaVifi_ayc_venue_admitted_definitions.spec";

using AirlockLib as _AycSliceAirlockLib;
using AycLib as _AycSliceLib;
using GuarantorLib as _AycSliceGuarantorLib;
using MintLib as _AycSliceMintLib;
using OtcLib as _AycSliceOtcLib;
using TerminationLib as _AycSliceTerminationLib;
using VARQLib as _AycSliceVARQLib;
using WaterfallLib as _AycSliceWaterfallLib;

// The registry rows the start binds, as ghosts tied to the harness's storage.
persistent ghost mapping(address => bool) ghostAycSliceListed;

hook Sload bool val _AycSlice.ayc.listed[KEY address venue] {
    require(ghostAycSliceListed[venue] == val, "SAFE: binds the read to the venue's listed flag");
}

hook Sstore _AycSlice.ayc.listed[KEY address venue] bool val {
    ghostAycSliceListed[venue] = val;
}

persistent ghost mapping(address => bool) ghostAycSliceClosed;

hook Sload bool val _AycSlice.ayc.closed[KEY address venue] {
    require(ghostAycSliceClosed[venue] == val, "SAFE: binds the read to the venue's closed flag");
}

hook Sstore _AycSlice.ayc.closed[KEY address venue] bool val {
    ghostAycSliceClosed[venue] = val;
}

persistent ghost mapping(address => uint256) ghostAycSliceCapRaisedAt;

hook Sload uint256 val _AycSlice.ayc.capRaisedAt[KEY address venue] {
    require(ghostAycSliceCapRaisedAt[venue] == val, "SAFE: binds the read to the venue's raise clock");
}

hook Sstore _AycSlice.ayc.capRaisedAt[KEY address venue] uint256 val {
    ghostAycSliceCapRaisedAt[venue] = val;
}

persistent ghost mapping(address => uint256) ghostAycSliceSilentSince;

hook Sload uint256 val _AycSlice.ayc.silentSince[KEY address venue] {
    require(ghostAycSliceSilentSince[venue] == val, "SAFE: binds the read to the venue's silence stamp");
}

hook Sstore _AycSlice.ayc.silentSince[KEY address venue] uint256 val {
    ghostAycSliceSilentSince[venue] = val;
}

persistent ghost mapping(address => uint256) ghostAycSliceRoundingBound;

hook Sload uint256 val _AycSlice.ayc.roundingBound[KEY address venue] {
    require(ghostAycSliceRoundingBound[venue] == val, "SAFE: binds the read to the venue's rounding bound");
}

hook Sstore _AycSlice.ayc.roundingBound[KEY address venue] uint256 val {
    ghostAycSliceRoundingBound[venue] = val;
}

// The gain ceiling and the freeze window as ghosts, so the start binds them whether or not the scene's code loads them.
persistent ghost mapping(address => uint256) ghostAycSliceMaxGainBps;

hook Sload uint256 val _AycSlice.ayc.params[KEY address venue].maxGainBps {
    require(ghostAycSliceMaxGainBps[venue] == val, "SAFE: binds the read to the venue's gain ceiling");
}

hook Sstore _AycSlice.ayc.params[KEY address venue].maxGainBps uint256 val {
    ghostAycSliceMaxGainBps[venue] = val;
}

persistent ghost mapping(address => uint256) ghostAycSliceFreezeWindow;

hook Sload uint256 val _AycSlice.ayc.params[KEY address venue].freezeWindow {
    require(ghostAycSliceFreezeWindow[venue] == val, "SAFE: binds the read to the venue's freeze window");
}

hook Sstore _AycSlice.ayc.params[KEY address venue].freezeWindow uint256 val {
    ghostAycSliceFreezeWindow[venue] = val;
}

// One venue's row: fully admitted while listed, the empty row once delisted or never listed; the raise clock, the
// closed flag and the silence stamp as their writers leave them.
function requireAycSliceVenueAsWritten(env e, address v) {
    require(ghostAycSliceListed[v] => (v != 0
        && currentContract.ayc.params[v].maxAge >= AYC_MAX_AGE_MIN_CVL()
        && currentContract.ayc.params[v].maxAge <= AYC_MAX_AGE_MAX_CVL()
        && currentContract.ayc.params[v].readGas >= AYC_READ_GAS_MIN_CVL()
        && currentContract.ayc.params[v].readGas <= AYC_READ_GAS_MAX_CVL()
        && currentContract.ayc.params[v].writeGas >= AYC_WRITE_GAS_MIN_CVL()
        && currentContract.ayc.params[v].writeGas <= AYC_WRITE_GAS_MAX_CVL()
        && ghostAycSliceMaxGainBps[v] <= 10000
        && ghostAycSliceFreezeWindow[v] <= MAX_PAUSE_DURATION_CVL()
        && ghostAycSliceRoundingBound[v] <= AYC_ROUNDING_UNIT_CVL()
        && ghostAycSliceCapRaisedAt[v] != 0),
        "SAFE: listAdapter refuses address zero and admits only these, and only stepAdapterCap rewrites the caps");
    require(!ghostAycSliceListed[v] => (currentContract.ayc.params[v].exposureCap == 0
        && currentContract.ayc.params[v].maxAge == 0
        && currentContract.ayc.params[v].readGas == 0
        && currentContract.ayc.params[v].writeGas == 0
        && ghostAycSliceMaxGainBps[v] == 0
        && ghostAycSliceFreezeWindow[v] == 0
        && ghostAycSliceRoundingBound[v] == 0
        && !ghostAycSliceClosed[v]
        && ghostAycSliceSilentSince[v] == 0
        && _AycSlice.markedOf(v) == 0),
        "SAFE: delistAdapter deletes the row and takes only a zero watermark; every other writer needs a listing");
    require(ghostAycSliceClosed[v] => currentContract.ayc.params[v].exposureCap == 0,
        "SAFE: stepAdapterCap closes a venue only on a step to zero and never raises a closed venue's cap");
    require(ghostAycSliceCapRaisedAt[v] <= e.block.timestamp && ghostAycSliceSilentSince[v] <= e.block.timestamp,
        "SAFE: listAdapter, a cap raise and markYield stamp these with the block's time");
}

// The venue list: at most four venues, the first three entries each listed, nonzero and apart from the others.
function requireAycSliceListAsWritten() {
    uint256 n = _AycSlice.venueCount();
    require(n <= AYC_MAX_VENUES_CVL(), "SAFE: listAdapter refuses a fifth venue, and only delistAdapter pops one");
    if (n > 0) {
        require(ghostAycSliceListed[_AycSlice.venueAt(0)],
            "SAFE: listAdapter sets the listing as it pushes the venue, and delistAdapter clears both");
    }
    if (n > 1) {
        require(ghostAycSliceListed[_AycSlice.venueAt(1)] && _AycSlice.venueAt(1) != _AycSlice.venueAt(0),
            "SAFE: listAdapter refuses a listed venue and sets the listing as it pushes the venue");
    }
    if (n > 2) {
        require(ghostAycSliceListed[_AycSlice.venueAt(2)] && _AycSlice.venueAt(2) != _AycSlice.venueAt(0)
            && _AycSlice.venueAt(2) != _AycSlice.venueAt(1),
            "SAFE: listAdapter refuses a listed venue and sets the listing as it pushes the venue");
    }
}

// The ramp the constructor writes once: a step of at most 500 bps and a ceiling of at most 4,000 bps.
function requireAycSliceRampAsBuilt() {
    require(_AycSlice.rampStepBps() > 0 && _AycSlice.rampStepBps() <= 500 && _AycSlice.rampCeilingBps() <= 4000,
        "SAFE: MetaVifi's constructor refuses a ramp outside these, and nothing rewrites it");
}

// The core's eight external libraries, which AycLib brings into the scene with the core's code.
definition AYC_SLICE_CORE_LIBRARY(address a) returns bool =
    a == _AycSliceAirlockLib || a == _AycSliceLib || a == _AycSliceGuarantorLib || a == _AycSliceMintLib
    || a == _AycSliceOtcLib || a == _AycSliceTerminationLib || a == _AycSliceVARQLib || a == _AycSliceWaterfallLib;

// The core's USDC is a constructor input the code takes as given; a precompile, the harness, one of the core's eight
// libraries or a venue stand-in is no token a deployment wires.
function requireAycSliceUsdcAsWired(address token) {
    require(to_mathint(token) > 255 && token != _AycSlice && !AYC_SLICE_CORE_LIBRARY(token)
        && token != _AycVenueA && token != _AycVenueB,
        "TRUSTED: the deployment wires the core's USDC to a token contract, whose balance read the scene models");
}

// The scene's start: the USDC's wiring, the list, both stand-ins' rows and the ramp.
function requireAycSliceAdmittedStart(env e) {
    requireAycSliceUsdcAsWired(_AycSlice.usdcTokenOf());
    requireAycSliceListAsWritten();
    requireAycSliceVenueAsWritten(e, _AycVenueA);
    requireAycSliceVenueAsWritten(e, _AycVenueB);
    requireAycSliceRampAsBuilt();
}

// The venue a rule reads takes the listed row: deployIdle reads only a listed venue, and every other read walks the
// list, so no code reads a venue's state through the empty row.
function requireAycSliceReadVenueListed(address v) {
    require(ghostAycSliceListed[v],
        "SAFE: AycLib reads the state of a listed venue only, whose price age and gas caps listAdapter admits");
}
