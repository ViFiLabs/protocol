// The waterfall slice's start as the core holds it, for the slice's admitted run files: the venue list, the rounding
// reserve, the books of a terminated currency and the USDC's wiring. The run files call it from the mark's token read.

using AirlockLib as _WfStartAirlockLib;
using AycLib as _WfStartAycLib;
using GuarantorLib as _WfStartGuarantorLib;
using MintLib as _WfStartMintLib;
using OtcLib as _WfStartOtcLib;
using TerminationLib as _WfStartTerminationLib;
using VARQLib as _WfStartVARQLib;
using WaterfallLib as _WfStartWaterfallLib;
using AycVenueStandIn as _WfStartAycVenue;

// AycLib's AYC_MAX_AGE_MIN and AYC_MAX_AGE_MAX, one day and thirty days in seconds.
definition WF_START_MAX_AGE_MIN_CVL() returns mathint = 86400;
definition WF_START_MAX_AGE_MAX_CVL() returns mathint = 2592000;

// AycLib's AYC_READ_GAS_MIN, AYC_READ_GAS_MAX, AYC_WRITE_GAS_MIN and AYC_WRITE_GAS_MAX.
definition WF_START_READ_GAS_MIN_CVL() returns mathint = 50000;
definition WF_START_READ_GAS_MAX_CVL() returns mathint = 1200000;
definition WF_START_WRITE_GAS_MIN_CVL() returns mathint = 150000;
definition WF_START_WRITE_GAS_MAX_CVL() returns mathint = 3000000;

// AycLib's AYC_MAX_VENUES, and the reserve's ceiling: five venues' rounding bounds of one unit, less the dust of one.
definition WF_START_MAX_VENUES_CVL() returns mathint = 5;
definition WF_START_RESERVE_MAX_CVL() returns mathint = 4;

// The scene's own contracts but the venue stand-in: the harness that stands in for the core and the core's eight
// external libraries, which the mark's two libraries bring into the scene with the core's code.
definition WF_START_SCENE_CONTRACT(address a) returns bool =
    a == _WaterfallMark || a == _WfStartAirlockLib || a == _WfStartAycLib || a == _WfStartGuarantorLib
    || a == _WfStartMintLib || a == _WfStartOtcLib || a == _WfStartTerminationLib || a == _WfStartVARQLib
    || a == _WfStartWaterfallLib;

// listAdapter refuses the zero address and asks a candidate for its core, its token and its synchrony, which no
// library or core answers; it writes the price age once and the gas caps past their check, as stepAdapterCap does.
function requireWfStartVenueAsListed(address venue) {
    require(venue != 0 && !WF_START_SCENE_CONTRACT(venue),
        "SAFE: listAdapter refuses the zero address and any contract its metaVifi, usdc and synchrony probes fail");
    require(currentContract.ayc.params[venue].maxAge >= WF_START_MAX_AGE_MIN_CVL()
        && currentContract.ayc.params[venue].maxAge <= WF_START_MAX_AGE_MAX_CVL(),
        "SAFE: listAdapter admits a price age of 1 to 30 days, and no setter writes it");
    require(currentContract.ayc.params[venue].readGas >= WF_START_READ_GAS_MIN_CVL()
        && currentContract.ayc.params[venue].readGas <= WF_START_READ_GAS_MAX_CVL()
        && currentContract.ayc.params[venue].writeGas >= WF_START_WRITE_GAS_MIN_CVL()
        && currentContract.ayc.params[venue].writeGas <= WF_START_WRITE_GAS_MAX_CVL(),
        "SAFE: listAdapter and stepAdapterCap write a listed venue's gas caps only past _requireGasCaps");
}

// The list's first three slots, the ones the mark's loop reads: each a venue as listed, none repeated.
function requireWfStartListAsHeld() {
    uint256 m = _WaterfallMark.venueCount();
    address v0 = _WaterfallMark.venueAt(0);
    address v1 = _WaterfallMark.venueAt(1);
    address v2 = _WaterfallMark.venueAt(2);
    require(m <= WF_START_MAX_VENUES_CVL(), "SAFE: listAdapter refuses a sixth venue, and only delistAdapter pops one");
    if (m > 0) {
        requireWfStartVenueAsListed(v0);
    }
    if (m > 1) {
        requireWfStartVenueAsListed(v1);
    }
    if (m > 2) {
        requireWfStartVenueAsListed(v2);
    }
    require((m <= 1 || v0 != v1) && (m <= 2 || (v2 != v0 && v2 != v1)),
        "SAFE: listAdapter refuses a listed venue and delistAdapter removes its one entry, so no venue repeats");
}

// The reserve the mark takes off a gain's backing, the one rounding book it loads.
function requireWfStartReserveAsHeld() {
    require(currentContract.ayc.roundingReserve <= WF_START_RESERVE_MAX_CVL(),
        "SAFE: deployIdle sets the reserve only to the funded bounds' sum less the dust: five bounds of 1, less 1");
}

// A terminated currency's hub and vault fee share, the two books of it the mark loads besides its escrow and rent.
function wfStartTerminatedHoldsNoHub(bytes32 id) returns bool {
    return !currentContract.currencies[id].terminated
        || (_WaterfallMark.hubOf(id) == 0 && _WaterfallMark.vaultFeeOf(id) == 0);
}

// The registry's first three slots, the ones the mark's loops read.
function requireWfStartTerminatedBooksEmpty() {
    uint256 n = _WaterfallMark.currencyCount();
    bytes32 c0 = _WaterfallMark.currencyAt(0);
    bytes32 c1 = _WaterfallMark.currencyAt(1);
    bytes32 c2 = _WaterfallMark.currencyAt(2);
    require((n <= 0 || wfStartTerminatedHoldsNoHub(c0)) && (n <= 1 || wfStartTerminatedHoldsNoHub(c1))
        && (n <= 2 || wfStartTerminatedHoldsNoHub(c2)),
        "SAFE: terminate zeroes a currency's hub and vault fee share, and no writer of either takes a terminated one");
}

// The core's USDC is a constructor input the code takes as given; the scene's token model answers its balance, and a
// precompile, the harness, one of the core's eight libraries or the venue stand-in is no token a deployment wires.
function requireWfStartUsdcAsWired(address token) {
    require(to_mathint(token) > 255 && !WF_START_SCENE_CONTRACT(token) && token != _WfStartAycVenue,
        "TRUSTED: the deployment wires the core's USDC to a token contract, whose balance read the scene models");
}

// The slice's start, held at the mark's one token read, its balance of the core's USDC, before the mark writes a book.
function requireWfStartAsHeld(address token) {
    requireWfStartUsdcAsWired(token);
    requireWfStartListAsHeld();
    requireWfStartReserveAsHeld();
    requireWfStartTerminatedBooksEmpty();
}
