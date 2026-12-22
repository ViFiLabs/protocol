// The core's registry rows the scene has no ghost for, as ghosts bound to its storage, and the listing
// function's conditions over the core's own ghosts, which the delisting reach's admitted run file imports.
// Its name sorts after the alias file's, so the alias is seen.

import "MetaVifi_ayc_venue_admitted_definitions.spec";

persistent ghost mapping(address => uint256) ghostMvCoreAycRoundingBound;

hook Sload uint256 val _MetaVifi.ayc.roundingBound[KEY address venue] {
    require(ghostMvCoreAycRoundingBound[venue] == val, "SAFE: binds the read to the venue's rounding bound");
}

hook Sstore _MetaVifi.ayc.roundingBound[KEY address venue] uint256 val {
    ghostMvCoreAycRoundingBound[venue] = val;
}

persistent ghost uint256 ghostMvCoreAycRoundingLiability;

hook Sload uint256 val _MetaVifi.ayc.roundingLiability {
    require(ghostMvCoreAycRoundingLiability == val, "SAFE: binds the read to the rounding liability");
}

hook Sstore _MetaVifi.ayc.roundingLiability uint256 val {
    ghostMvCoreAycRoundingLiability = val;
}

persistent ghost uint256 ghostMvCoreAycRoundingReserve;

hook Sload uint256 val _MetaVifi.ayc.roundingReserve {
    require(ghostMvCoreAycRoundingReserve == val, "SAFE: binds the read to the rounding reserve");
}

hook Sstore _MetaVifi.ayc.roundingReserve uint256 val {
    ghostMvCoreAycRoundingReserve = val;
}

// One venue's row as listAdapter and its setters leave it: the caps, the gain ceiling, the price age, the freeze
// window and the rounding bound while it is listed; the raise clock, the closed flag and the silence stamp always.
function requireMvCoreVenueAsAdmitted(env e, address v) {
    require(ghostMvAycListed[v] => (
        currentContract.ayc.params[v].readGas >= AYC_READ_GAS_MIN_CVL()
        && currentContract.ayc.params[v].readGas <= AYC_READ_GAS_MAX_CVL()
        && currentContract.ayc.params[v].writeGas >= AYC_WRITE_GAS_MIN_CVL()
        && currentContract.ayc.params[v].writeGas <= AYC_WRITE_GAS_MAX_CVL()),
        "SAFE: listAdapter and stepAdapterCap write a listed venue's gas caps only past _requireGasCaps");
    require(ghostMvAycListed[v] => v != 0,
        "SAFE: listAdapter refuses address zero, and only listAdapter sets a listing");
    require(ghostMvAycListed[v] => currentContract.ayc.params[v].maxGainBps <= 10000,
        "SAFE: listAdapter admits a gain ceiling of at most 10,000 bps, and no setter writes it");
    require(ghostMvAycListed[v] => (currentContract.ayc.params[v].maxAge >= AYC_MAX_AGE_MIN_CVL()
        && currentContract.ayc.params[v].maxAge <= AYC_MAX_AGE_MAX_CVL()),
        "SAFE: listAdapter admits a price age of 1 to 30 days, and no setter writes it");
    require(ghostMvAycListed[v] => currentContract.ayc.params[v].freezeWindow <= MAX_PAUSE_DURATION_CVL(),
        "SAFE: listAdapter holds the freeze window under pauseMax, MetaVifi's constructor pauseMax under 7 days");
    require(ghostMvAycListed[v] => ghostMvCoreAycRoundingBound[v] <= AYC_ROUNDING_UNIT_CVL(),
        "SAFE: listAdapter stores the venue's rounding bound only at most one unit");
    require(ghostMvAycCapRaisedAt256[v] <= e.block.timestamp,
        "SAFE: listAdapter and _stepExposure's raise stamp the raise clock with the block's time");
    require(ghostMvAycClosed[v] => currentContract.ayc.params[v].exposureCap == 0,
        "SAFE: _stepExposure closes a venue on a step to zero and never raises a closed venue's cap");
    require(ghostMvAycSilentSince256[v] <= e.block.timestamp,
        "SAFE: only WaterfallLib's markYield stamps a silent venue, with the block's time");
}

// The registry's rounding books as deployIdle and delistAdapter keep them.
function requireMvCoreRoundingAsKept() {
    require(ghostMvCoreAycRoundingLiability <= AYC_MAX_VENUES_CVL() * AYC_ROUNDING_UNIT_CVL()
        && ghostMvCoreAycRoundingReserve <= AYC_MAX_VENUES_CVL() * AYC_ROUNDING_UNIT_CVL(),
        "SAFE: delistAdapter and deployIdle keep the liability a sum of four bounds at most, the reserve its peak");
}

// A list of one venue as listAdapter pushes it: listed, and one mark over it fits a transaction.
function requireMvCoreOneOnTheList(address a) {
    require(ghostMvAycListed[a],
        "SAFE: listAdapter sets the listing as it pushes the venue, and delistAdapter clears both");
    require(AYC_NEEDED_GAS_N_CVL(1, currentContract.ayc.params[a].readGas) <= AYC_TX_GAS_CAP_CVL(),
        "SAFE: listAdapter and stepAdapterCap run _requireFits, so one mark over the venue set fits a transaction");
}

// A list of two venues as listAdapter pushes them: two listed venues, and one mark over both fits a transaction.
function requireMvCoreTwoOnTheList(address a, address b) {
    require(a != b && ghostMvAycListed[a] && ghostMvAycListed[b],
        "SAFE: listAdapter refuses a listed venue and sets the listing as it pushes, and delistAdapter clears both");
    require(AYC_NEEDED_GAS_N_CVL(2, currentContract.ayc.params[a].readGas + currentContract.ayc.params[b].readGas)
            <= AYC_TX_GAS_CAP_CVL(),
        "SAFE: listAdapter and stepAdapterCap run _requireFits, so one mark over the venue set fits a transaction");
}
