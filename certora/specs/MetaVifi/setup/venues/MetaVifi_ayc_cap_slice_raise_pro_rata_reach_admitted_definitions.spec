// The AYC cap order slice's admitted start as AycLib's writers leave it. Own file: the scene's admitted runs share it.

// The registry rows as ghosts bound to the harness's storage. The file's name sorts after the alias file's, so the
// alias is seen.

import "MetaVifi_ayc_venue_admitted_definitions.spec";

using AirlockLib as _AycOrderAirlockLib;
using AycLib as _AycOrderLib;
using GuarantorLib as _AycOrderGuarantorLib;
using MintLib as _AycOrderMintLib;
using OtcLib as _AycOrderOtcLib;
using TerminationLib as _AycOrderTerminationLib;
using VARQLib as _AycOrderVARQLib;
using WaterfallLib as _AycOrderWaterfallLib;

persistent ghost mapping(address => bool) ghostAycOrderAycListed;

hook Sload bool val _AycOrder.ayc.listed[KEY address venue] {
    require(ghostAycOrderAycListed[venue] == val, "SAFE: binds the read to the venue's listed flag");
}

hook Sstore _AycOrder.ayc.listed[KEY address venue] bool val {
    ghostAycOrderAycListed[venue] = val;
}

persistent ghost mapping(address => uint256) ghostAycOrderAycRoundingBound;

hook Sload uint256 val _AycOrder.ayc.roundingBound[KEY address venue] {
    require(ghostAycOrderAycRoundingBound[venue] == val, "SAFE: binds the read to the venue's rounding bound");
}

hook Sstore _AycOrder.ayc.roundingBound[KEY address venue] uint256 val {
    ghostAycOrderAycRoundingBound[venue] = val;
}

persistent ghost mapping(address => uint256) ghostAycOrderAycCapRaisedAt;

hook Sload uint256 val _AycOrder.ayc.capRaisedAt[KEY address venue] {
    require(ghostAycOrderAycCapRaisedAt[venue] == val, "SAFE: binds the read to the venue's raise clock");
}

hook Sstore _AycOrder.ayc.capRaisedAt[KEY address venue] uint256 val {
    ghostAycOrderAycCapRaisedAt[venue] = val;
}

persistent ghost mapping(address => bool) ghostAycOrderAycClosed;

hook Sload bool val _AycOrder.ayc.closed[KEY address venue] {
    require(ghostAycOrderAycClosed[venue] == val, "SAFE: binds the read to the venue's closed flag");
}

hook Sstore _AycOrder.ayc.closed[KEY address venue] bool val {
    ghostAycOrderAycClosed[venue] = val;
}

persistent ghost mapping(address => uint256) ghostAycOrderAycSilentSince;

hook Sload uint256 val _AycOrder.ayc.silentSince[KEY address venue] {
    require(ghostAycOrderAycSilentSince[venue] == val, "SAFE: binds the read to the venue's silence stamp");
}

hook Sstore _AycOrder.ayc.silentSince[KEY address venue] uint256 val {
    ghostAycOrderAycSilentSince[venue] = val;
}

persistent ghost uint256 ghostAycOrderAycRoundingLiability;

hook Sload uint256 val _AycOrder.ayc.roundingLiability {
    require(ghostAycOrderAycRoundingLiability == val, "SAFE: binds the read to the rounding liability");
}

hook Sstore _AycOrder.ayc.roundingLiability uint256 val {
    ghostAycOrderAycRoundingLiability = val;
}

persistent ghost uint256 ghostAycOrderAycRoundingReserve;

hook Sload uint256 val _AycOrder.ayc.roundingReserve {
    require(ghostAycOrderAycRoundingReserve == val, "SAFE: binds the read to the rounding reserve");
}

hook Sstore _AycOrder.ayc.roundingReserve uint256 val {
    ghostAycOrderAycRoundingReserve = val;
}

// The gain ceiling and the freeze window as ghosts: no code of this scene loads either field, and the prover compiles
// a direct storage read only of a field the scene's code loads.
persistent ghost mapping(address => uint256) ghostAycOrderAycMaxGainBps;

hook Sload uint256 val _AycOrder.ayc.params[KEY address venue].maxGainBps {
    require(ghostAycOrderAycMaxGainBps[venue] == val, "SAFE: binds the read to the venue's gain ceiling");
}

hook Sstore _AycOrder.ayc.params[KEY address venue].maxGainBps uint256 val {
    ghostAycOrderAycMaxGainBps[venue] = val;
}

persistent ghost mapping(address => uint256) ghostAycOrderAycFreezeWindow;

hook Sload uint256 val _AycOrder.ayc.params[KEY address venue].freezeWindow {
    require(ghostAycOrderAycFreezeWindow[venue] == val, "SAFE: binds the read to the venue's freeze window");
}

hook Sstore _AycOrder.ayc.params[KEY address venue].freezeWindow uint256 val {
    ghostAycOrderAycFreezeWindow[venue] = val;
}

// One venue's row as listAdapter and its setters leave it: the caps, the gain ceiling, the price age, the freeze
// window and the rounding bound while it is listed; the raise clock, the closed flag and the silence stamp always.
function requireAycOrderVenueAsAdmitted(env e, address v) {
    require(ghostAycOrderAycListed[v] => (
        currentContract.ayc.params[v].readGas >= AYC_READ_GAS_MIN_CVL()
        && currentContract.ayc.params[v].readGas <= AYC_READ_GAS_MAX_CVL()
        && currentContract.ayc.params[v].writeGas >= AYC_WRITE_GAS_MIN_CVL()
        && currentContract.ayc.params[v].writeGas <= AYC_WRITE_GAS_MAX_CVL()),
        "SAFE: listAdapter and stepAdapterCap write a listed venue's gas caps only past _requireGasCaps");
    require(ghostAycOrderAycListed[v] => v != 0,
        "SAFE: listAdapter refuses address zero, and only listAdapter sets a listing");
    require(ghostAycOrderAycListed[v] => ghostAycOrderAycMaxGainBps[v] <= 10000,
        "SAFE: listAdapter admits a gain ceiling of at most 10,000 bps, and no setter writes it");
    require(ghostAycOrderAycListed[v] => (currentContract.ayc.params[v].maxAge >= AYC_MAX_AGE_MIN_CVL()
        && currentContract.ayc.params[v].maxAge <= AYC_MAX_AGE_MAX_CVL()),
        "SAFE: listAdapter admits a price age of 1 to 30 days, and no setter writes it");
    require(ghostAycOrderAycListed[v] => ghostAycOrderAycFreezeWindow[v] <= MAX_PAUSE_DURATION_CVL(),
        "SAFE: listAdapter holds the freeze window under pauseMax, MetaVifi's constructor pauseMax under 7 days");
    require(ghostAycOrderAycListed[v] => ghostAycOrderAycRoundingBound[v] <= AYC_ROUNDING_UNIT_CVL(),
        "SAFE: listAdapter stores the venue's rounding bound only at most one unit");
    require(ghostAycOrderAycCapRaisedAt[v] <= e.block.timestamp,
        "SAFE: listAdapter and _stepExposure's raise stamp the raise clock with the block's time");
    require(ghostAycOrderAycClosed[v] => currentContract.ayc.params[v].exposureCap == 0,
        "SAFE: _stepExposure closes a venue on a step to zero and never raises a closed venue's cap");
    require(ghostAycOrderAycSilentSince[v] <= e.block.timestamp,
        "SAFE: only WaterfallLib's markYield stamps a silent venue, with the block's time");
}

// The registry's rounding books as deployIdle and delistAdapter keep them.
function requireAycOrderRoundingAsKept() {
    require(ghostAycOrderAycRoundingLiability <= AYC_MAX_VENUES_CVL() * AYC_ROUNDING_UNIT_CVL()
        && ghostAycOrderAycRoundingReserve <= AYC_MAX_VENUES_CVL() * AYC_ROUNDING_UNIT_CVL(),
        "SAFE: delistAdapter and deployIdle keep the liability a sum of five bounds at most, the reserve its peak");
}

// A list of one venue as listAdapter pushes it: listed, and one mark over it fits a transaction.
function requireAycOrderOneOnTheList(address a) {
    require(ghostAycOrderAycListed[a],
        "SAFE: listAdapter sets the listing as it pushes the venue, and delistAdapter clears both");
    require(AYC_NEEDED_GAS_N_CVL(1, currentContract.ayc.params[a].readGas) <= AYC_TX_GAS_CAP_CVL(),
        "SAFE: listAdapter and stepAdapterCap run _requireFits, so one mark over the venue set fits a transaction");
}

// A list of two venues as listAdapter pushes them: two listed venues, and one mark over both fits a transaction.
function requireAycOrderTwoOnTheList(address a, address b) {
    require(a != b && ghostAycOrderAycListed[a] && ghostAycOrderAycListed[b],
        "SAFE: listAdapter refuses a listed venue and sets the listing as it pushes, and delistAdapter clears both");
    require(AYC_NEEDED_GAS_N_CVL(2, currentContract.ayc.params[a].readGas + currentContract.ayc.params[b].readGas)
            <= AYC_TX_GAS_CAP_CVL(),
        "SAFE: listAdapter and stepAdapterCap run _requireFits, so one mark over the venue set fits a transaction");
}

// A venue off the list has the empty row and no watermark: delistAdapter deletes the row, and every other writer
// needs a listing. The raise clock stays, as delistAdapter leaves it.
function requireAycOrderVenueEmptyOffTheList(address v) {
    require(!ghostAycOrderAycListed[v] => (currentContract.ayc.params[v].exposureCap == 0
        && currentContract.ayc.params[v].maxAge == 0
        && currentContract.ayc.params[v].readGas == 0
        && currentContract.ayc.params[v].writeGas == 0
        && ghostAycOrderAycMaxGainBps[v] == 0
        && ghostAycOrderAycFreezeWindow[v] == 0
        && ghostAycOrderAycRoundingBound[v] == 0
        && !ghostAycOrderAycClosed[v]
        && ghostAycOrderAycSilentSince[v] == 0
        && _AycOrder.markedOf(v) == 0),
        "SAFE: delistAdapter deletes the row and takes only a zero watermark; every other writer needs a listing");
    require(ghostAycOrderAycListed[v] => ghostAycOrderAycCapRaisedAt[v] != 0,
        "SAFE: listAdapter stamps the raise clock with the block's time, which is past zero");
}

// The venue list: at most five venues, the first three entries each listed, nonzero and apart from the others.
function requireAycOrderListAsWritten() {
    uint256 n = _AycOrder.venueCount();
    require(n <= AYC_MAX_VENUES_CVL(), "SAFE: listAdapter refuses a sixth venue, and only delistAdapter pops one");
    if (n > 0) {
        require(ghostAycOrderAycListed[_AycOrder.venueAt(0)],
            "SAFE: listAdapter sets the listing as it pushes the venue, and delistAdapter clears both");
    }
    if (n > 1) {
        require(ghostAycOrderAycListed[_AycOrder.venueAt(1)] && _AycOrder.venueAt(1) != _AycOrder.venueAt(0),
            "SAFE: listAdapter refuses a listed venue and sets the listing as it pushes the venue");
    }
    if (n > 2) {
        require(ghostAycOrderAycListed[_AycOrder.venueAt(2)] && _AycOrder.venueAt(2) != _AycOrder.venueAt(0)
            && _AycOrder.venueAt(2) != _AycOrder.venueAt(1),
            "SAFE: listAdapter refuses a listed venue and sets the listing as it pushes the venue");
    }
}

// The core's eight external libraries, which AycLib brings into the scene with the core's code.
definition AYC_ORDER_CORE_LIBRARY(address a) returns bool =
    a == _AycOrderAirlockLib || a == _AycOrderLib || a == _AycOrderGuarantorLib || a == _AycOrderMintLib
    || a == _AycOrderOtcLib || a == _AycOrderTerminationLib || a == _AycOrderVARQLib || a == _AycOrderWaterfallLib;

// The core's USDC is a constructor input the code takes as given; a precompile, the harness, one of the core's eight
// libraries or a venue stand-in is no token a deployment wires.
function requireAycOrderUsdcAsWired(address token) {
    require(to_mathint(token) > 255 && token != _AycOrder && !AYC_ORDER_CORE_LIBRARY(token)
        && token != _AycVenueA && token != _AycVenueB,
        "TRUSTED: the deployment wires the core's USDC to a token contract, whose balance read the scene models");
}

// The scene's start: the USDC's wiring, the list, both stand-ins' rows on and off the list, the rounding books, and
// the gas fit of the two stand-ins when they are the list.
function requireAycOrderAdmittedStart(env e) {
    requireAycOrderUsdcAsWired(_AycOrder.usdcTokenOf());
    requireAycOrderListAsWritten();
    requireAycOrderVenueAsAdmitted(e, _AycVenueA);
    requireAycOrderVenueAsAdmitted(e, _AycVenueB);
    requireAycOrderVenueEmptyOffTheList(_AycVenueA);
    requireAycOrderVenueEmptyOffTheList(_AycVenueB);
    requireAycOrderRoundingAsKept();
    if (mvAycCapOrderListsTheTwoStandIns()) {
        requireAycOrderTwoOnTheList(_AycVenueA, _AycVenueB);
    }
}
