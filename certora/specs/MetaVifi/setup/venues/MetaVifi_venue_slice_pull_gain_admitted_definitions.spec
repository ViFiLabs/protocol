// The venue slice's registry rows as ghosts bound to the harness's storage, and listAdapter's
// conditions on them, which the payout rule's admitted run file imports. Its name sorts after the alias
// file's, so the alias is seen.

import "MetaVifi_ayc_venue_admitted_definitions.spec";

persistent ghost mapping(address => bool) ghostWfMarkAycListed;

hook Sload bool val _WaterfallMark.ayc.listed[KEY address venue] {
    require(ghostWfMarkAycListed[venue] == val, "SAFE: binds the read to the venue's listed flag");
}

hook Sstore _WaterfallMark.ayc.listed[KEY address venue] bool val {
    ghostWfMarkAycListed[venue] = val;
}

persistent ghost mapping(address => uint256) ghostWfMarkAycRoundingBound;

hook Sload uint256 val _WaterfallMark.ayc.roundingBound[KEY address venue] {
    require(ghostWfMarkAycRoundingBound[venue] == val, "SAFE: binds the read to the venue's rounding bound");
}

hook Sstore _WaterfallMark.ayc.roundingBound[KEY address venue] uint256 val {
    ghostWfMarkAycRoundingBound[venue] = val;
}

persistent ghost mapping(address => uint256) ghostWfMarkAycCapRaisedAt;

hook Sload uint256 val _WaterfallMark.ayc.capRaisedAt[KEY address venue] {
    require(ghostWfMarkAycCapRaisedAt[venue] == val, "SAFE: binds the read to the venue's raise clock");
}

hook Sstore _WaterfallMark.ayc.capRaisedAt[KEY address venue] uint256 val {
    ghostWfMarkAycCapRaisedAt[venue] = val;
}

persistent ghost mapping(address => bool) ghostWfMarkAycClosed;

hook Sload bool val _WaterfallMark.ayc.closed[KEY address venue] {
    require(ghostWfMarkAycClosed[venue] == val, "SAFE: binds the read to the venue's closed flag");
}

hook Sstore _WaterfallMark.ayc.closed[KEY address venue] bool val {
    ghostWfMarkAycClosed[venue] = val;
}

persistent ghost mapping(address => uint256) ghostWfMarkAycSilentSince;

hook Sload uint256 val _WaterfallMark.ayc.silentSince[KEY address venue] {
    require(ghostWfMarkAycSilentSince[venue] == val, "SAFE: binds the read to the venue's silence stamp");
}

hook Sstore _WaterfallMark.ayc.silentSince[KEY address venue] uint256 val {
    ghostWfMarkAycSilentSince[venue] = val;
}

persistent ghost uint256 ghostWfMarkAycRoundingLiability;

hook Sload uint256 val _WaterfallMark.ayc.roundingLiability {
    require(ghostWfMarkAycRoundingLiability == val, "SAFE: binds the read to the rounding liability");
}

hook Sstore _WaterfallMark.ayc.roundingLiability uint256 val {
    ghostWfMarkAycRoundingLiability = val;
}

persistent ghost uint256 ghostWfMarkAycRoundingReserve;

hook Sload uint256 val _WaterfallMark.ayc.roundingReserve {
    require(ghostWfMarkAycRoundingReserve == val, "SAFE: binds the read to the rounding reserve");
}

hook Sstore _WaterfallMark.ayc.roundingReserve uint256 val {
    ghostWfMarkAycRoundingReserve = val;
}

// The gain ceiling and the freeze window as ghosts: no code of this scene loads either field, and the prover compiles
// a direct storage read only of a field the scene's code loads.
persistent ghost mapping(address => uint256) ghostWfMarkAycMaxGainBps;

hook Sload uint256 val _WaterfallMark.ayc.params[KEY address venue].maxGainBps {
    require(ghostWfMarkAycMaxGainBps[venue] == val, "SAFE: binds the read to the venue's gain ceiling");
}

hook Sstore _WaterfallMark.ayc.params[KEY address venue].maxGainBps uint256 val {
    ghostWfMarkAycMaxGainBps[venue] = val;
}

persistent ghost mapping(address => uint256) ghostWfMarkAycFreezeWindow;

hook Sload uint256 val _WaterfallMark.ayc.params[KEY address venue].freezeWindow {
    require(ghostWfMarkAycFreezeWindow[venue] == val, "SAFE: binds the read to the venue's freeze window");
}

hook Sstore _WaterfallMark.ayc.params[KEY address venue].freezeWindow uint256 val {
    ghostWfMarkAycFreezeWindow[venue] = val;
}

// One venue's row as listAdapter and its setters leave it: the caps, the gain ceiling, the price age, the freeze
// window and the rounding bound while it is listed; the raise clock, the closed flag and the silence stamp always.
function requireWfMarkVenueAsAdmitted(env e, address v) {
    require(ghostWfMarkAycListed[v] => (
        currentContract.ayc.params[v].readGas >= AYC_READ_GAS_MIN_CVL()
        && currentContract.ayc.params[v].readGas <= AYC_READ_GAS_MAX_CVL()
        && currentContract.ayc.params[v].writeGas >= AYC_WRITE_GAS_MIN_CVL()
        && currentContract.ayc.params[v].writeGas <= AYC_WRITE_GAS_MAX_CVL()),
        "SAFE: listAdapter and stepAdapterCap write a listed venue's gas caps only past _requireGasCaps");
    require(ghostWfMarkAycListed[v] => v != 0,
        "SAFE: listAdapter refuses address zero, and only listAdapter sets a listing");
    require(ghostWfMarkAycListed[v] => ghostWfMarkAycMaxGainBps[v] <= 10000,
        "SAFE: listAdapter admits a gain ceiling of at most 10,000 bps, and no setter writes it");
    require(ghostWfMarkAycListed[v] => (currentContract.ayc.params[v].maxAge >= AYC_MAX_AGE_MIN_CVL()
        && currentContract.ayc.params[v].maxAge <= AYC_MAX_AGE_MAX_CVL()),
        "SAFE: listAdapter admits a price age of 1 to 30 days, and no setter writes it");
    require(ghostWfMarkAycListed[v] => ghostWfMarkAycFreezeWindow[v] <= MAX_PAUSE_DURATION_CVL(),
        "SAFE: listAdapter holds the freeze window under pauseMax, MetaVifi's constructor pauseMax under 7 days");
    require(ghostWfMarkAycListed[v] => ghostWfMarkAycRoundingBound[v] <= AYC_ROUNDING_UNIT_CVL(),
        "SAFE: listAdapter stores the venue's rounding bound only at most one unit");
    require(ghostWfMarkAycCapRaisedAt[v] <= e.block.timestamp,
        "SAFE: listAdapter and _stepExposure's raise stamp the raise clock with the block's time");
    require(ghostWfMarkAycClosed[v] => currentContract.ayc.params[v].exposureCap == 0,
        "SAFE: _stepExposure closes a venue on a step to zero and never raises a closed venue's cap");
    require(ghostWfMarkAycSilentSince[v] <= e.block.timestamp,
        "SAFE: only WaterfallLib's markYield stamps a silent venue, with the block's time");
}

// The registry's rounding books as deployIdle and delistAdapter keep them.
function requireWfMarkRoundingAsKept() {
    require(ghostWfMarkAycRoundingLiability <= AYC_MAX_VENUES_CVL() * AYC_ROUNDING_UNIT_CVL()
        && ghostWfMarkAycRoundingReserve <= AYC_MAX_VENUES_CVL() * AYC_ROUNDING_UNIT_CVL(),
        "SAFE: delistAdapter and deployIdle keep the liability a sum of four bounds at most, the reserve its peak");
}

// A listed venue is a contract the deployment wires; a precompile (address 255 or below) is none, and a call into
// one runs the precompile, not the stand-in.
function requireWfMarkVenueOffPrecompiles(address v) {
    require(to_mathint(v) > 255, "TRUSTED: a listed venue is a contract, no precompile");
}

// A list of one venue as listAdapter pushes it: listed, and one mark over it fits a transaction.
function requireWfMarkOneOnTheList(address a) {
    require(ghostWfMarkAycListed[a],
        "SAFE: listAdapter sets the listing as it pushes the venue, and delistAdapter clears both");
    require(AYC_NEEDED_GAS_N_CVL(1, currentContract.ayc.params[a].readGas) <= AYC_TX_GAS_CAP_CVL(),
        "SAFE: listAdapter and stepAdapterCap run _requireFits, so one mark over the venue set fits a transaction");
}

// A list of two venues as listAdapter pushes them: two listed venues, and one mark over both fits a transaction.
function requireWfMarkTwoOnTheList(address a, address b) {
    require(a != b && ghostWfMarkAycListed[a] && ghostWfMarkAycListed[b],
        "SAFE: listAdapter refuses a listed venue and sets the listing as it pushes, and delistAdapter clears both");
    require(AYC_NEEDED_GAS_N_CVL(2, currentContract.ayc.params[a].readGas + currentContract.ayc.params[b].readGas)
            <= AYC_TX_GAS_CAP_CVL(),
        "SAFE: listAdapter and stepAdapterCap run _requireFits, so one mark over the venue set fits a transaction");
}
