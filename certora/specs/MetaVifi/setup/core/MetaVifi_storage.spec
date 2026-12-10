// Split from the floor for its size; every mode layer and every joint takes these mirrors through the floor.

// --- MetaVifi Scalars ---

// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mathint ghostMvAU256 {
    init_state axiom ghostMvAU256 == 0;
    axiom ghostMvAU256 >= 0 && ghostMvAU256 <= max_uint256;
}
hook Sload uint256 val _MetaVifi.aU {
    require(require_uint256(ghostMvAU256) == val, "SAFE: binds the read to the float");
}
hook Sstore _MetaVifi.aU uint256 val {
    ghostMvAU256 = val;
}

// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mathint ghostMvTU256 {
    init_state axiom ghostMvTU256 == 0;
    axiom ghostMvTU256 >= 0 && ghostMvTU256 <= max_uint256;
}
hook Sload uint256 val _MetaVifi.tU {
    require(require_uint256(ghostMvTU256) == val, "SAFE: binds the read to the manager fee purse");
}
hook Sstore _MetaVifi.tU uint256 val {
    ghostMvTU256 = val;
}

// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mathint ghostMvAResU256 {
    init_state axiom ghostMvAResU256 == 0;
    axiom ghostMvAResU256 >= 0 && ghostMvAResU256 <= max_uint256;
}
hook Sload uint256 val _MetaVifi.aResU {
    require(require_uint256(ghostMvAResU256) == val,
        "SAFE: binds the read to the float reserved for fulfilled vault epochs");
}
hook Sstore _MetaVifi.aResU uint256 val {
    ghostMvAResU256 = val;
}

persistent ghost address ghostMvVault {
    init_state axiom ghostMvVault == 0;
}
hook Sload address val _MetaVifi.vault {
    require(ghostMvVault == val, "SAFE: binds the read to the bound vault");
}
hook Sstore _MetaVifi.vault address val {
    ghostMvVault = val;
}

persistent ghost address ghostMvFactory {
    init_state axiom ghostMvFactory == 0;
}
hook Sload address val _MetaVifi.factory {
    require(ghostMvFactory == val, "SAFE: binds the read to the bound factory");
}
hook Sstore _MetaVifi.factory address val {
    ghostMvFactory = val;
}

persistent ghost address ghostMvAdapter {
    init_state axiom ghostMvAdapter == 0;
}
hook Sload address val _MetaVifi.adapter {
    require(ghostMvAdapter == val, "SAFE: binds the read to the deprecated single venue pointer");
}
hook Sstore _MetaVifi.adapter address val {
    ghostMvAdapter = val;
}

// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mathint ghostMvPausedUntil256 {
    init_state axiom ghostMvPausedUntil256 == 0;
    axiom ghostMvPausedUntil256 >= 0 && ghostMvPausedUntil256 <= max_uint256;
}
hook Sload uint256 val _MetaVifi.pausedUntil {
    require(require_uint256(ghostMvPausedUntil256) == val, "SAFE: binds the read to the global pause deadline");
}
hook Sstore _MetaVifi.pausedUntil uint256 val {
    ghostMvPausedUntil256 = val;
}

persistent ghost address ghostMvKeeper {
    init_state axiom ghostMvKeeper == 0;
}
hook Sload address val _MetaVifi.keeper {
    require(ghostMvKeeper == val, "SAFE: binds the read to the bound keeper");
}
hook Sstore _MetaVifi.keeper address val {
    ghostMvKeeper = val;
}

// --- Retired Slots ---

// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mathint ghostMvRetiredThetaBreachedAtOf256 {
    init_state axiom ghostMvRetiredThetaBreachedAtOf256 == 0;
    axiom ghostMvRetiredThetaBreachedAtOf256 >= 0 && ghostMvRetiredThetaBreachedAtOf256 <= max_uint256;
}
hook Sload uint256 val _MetaVifi.retiredThetaBreachedAtOf[KEY bytes32 id] {
    require(require_uint256(ghostMvRetiredThetaBreachedAtOf256) == val,
        "SAFE: binds the read to the retired breach time slot");
}
hook Sstore _MetaVifi.retiredThetaBreachedAtOf[KEY bytes32 id] uint256 val {
    ghostMvRetiredThetaBreachedAtOf256 = val;
}

// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mathint ghostMvPausedForOf256 {
    init_state axiom ghostMvPausedForOf256 == 0;
    axiom ghostMvPausedForOf256 >= 0 && ghostMvPausedForOf256 <= max_uint256;
}
hook Sload uint256 val _MetaVifi.pausedForOf[KEY bytes32 id] {
    require(require_uint256(ghostMvPausedForOf256) == val, "SAFE: binds the read to the retired paused time slot");
}
hook Sstore _MetaVifi.pausedForOf[KEY bytes32 id] uint256 val {
    ghostMvPausedForOf256 = val;
}

// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mathint ghostMvPauseStartedAtOf256 {
    init_state axiom ghostMvPauseStartedAtOf256 == 0;
    axiom ghostMvPauseStartedAtOf256 >= 0 && ghostMvPauseStartedAtOf256 <= max_uint256;
}
hook Sload uint256 val _MetaVifi.pauseStartedAtOf[KEY bytes32 id] {
    require(require_uint256(ghostMvPauseStartedAtOf256) == val, "SAFE: binds the read to the retired pause start slot");
}
hook Sstore _MetaVifi.pauseStartedAtOf[KEY bytes32 id] uint256 val {
    ghostMvPauseStartedAtOf256 = val;
}

// --- MetaVifi Arrays ---

persistent ghost mapping(mathint => bytes32) ghostMvCurrencyIdsElements {
    init_state axiom forall mathint i. ghostMvCurrencyIdsElements[i] == to_bytes32(0);
}
persistent ghost mathint ghostMvCurrencyIdsLength {
    init_state axiom ghostMvCurrencyIdsLength == 0;
    // UNSAFE: the registry holds at most MAX_CURRENCY_IDS() currencies, a cap the core does not enforce
    axiom ghostMvCurrencyIdsLength >= 0 && ghostMvCurrencyIdsLength <= MAX_CURRENCY_IDS();
    // SAFE: registerCurrency only pushes, so no element past the length was ever written.
    axiom forall mathint i. i >= ghostMvCurrencyIdsLength => ghostMvCurrencyIdsElements[i] == to_bytes32(0);
}
hook Sload uint256 val _MetaVifi.currencyIds.(offset 0) {
    require(require_uint256(ghostMvCurrencyIdsLength) == val,
        "SAFE: binds the read to the number of registered currencies");
}
hook Sstore _MetaVifi.currencyIds.(offset 0) uint256 val {
    ghostMvCurrencyIdsLength = val;
}
hook Sload bytes32 val _MetaVifi.currencyIds[INDEX uint256 i] {
    require(ghostMvCurrencyIdsElements[i] == val, "SAFE: binds the read to the registered currency at that position");
}
hook Sstore _MetaVifi.currencyIds[INDEX uint256 i] bytes32 val {
    ghostMvCurrencyIdsElements[i] = val;
}

// --- AYC Registry ---

persistent ghost mapping(mathint => address) ghostMvAycVenuesElements {
    init_state axiom forall mathint i. ghostMvAycVenuesElements[i] == 0;
}
// No tail axiom, since a delisting shortens the list.
persistent ghost mathint ghostMvAycVenuesLength {
    init_state axiom ghostMvAycVenuesLength == 0;
    // UNSAFE: the registry lists at most MAX_AYC_VENUES() venues, a cap the core does not enforce
    axiom ghostMvAycVenuesLength >= 0 && ghostMvAycVenuesLength <= MAX_AYC_VENUES();
}
hook Sload uint256 val _MetaVifi.ayc.venues.length {
    require(require_uint256(ghostMvAycVenuesLength) == val, "SAFE: binds the read to the number of listed venues");
}
hook Sstore _MetaVifi.ayc.venues.length uint256 val {
    ghostMvAycVenuesLength = val;
}
hook Sload address val _MetaVifi.ayc.venues[INDEX uint256 i] {
    require(ghostMvAycVenuesElements[i] == val, "SAFE: binds the read to the listed venue at that position");
}
hook Sstore _MetaVifi.ayc.venues[INDEX uint256 i] address val {
    ghostMvAycVenuesElements[i] = val;
}

persistent ghost mapping(address => bool) ghostMvAycListed {
    init_state axiom forall address k. ghostMvAycListed[k] == false;
}
hook Sload bool val _MetaVifi.ayc.listed[KEY address venue] {
    require(VALID_VENUE(venue) || !val,
        "UNSAFE: a venue outside the two pinned venues is never listed, so its row reads empty");
    require(ghostMvAycListed[venue] == val, "SAFE: binds the read to the venue's listed flag");
}
hook Sstore _MetaVifi.ayc.listed[KEY address venue] bool val {
    require(VALID_VENUE(venue),
        "UNSAFE: no venue outside the two pinned venues is listed, so no door writes its row");
    ghostMvAycListed[venue] = val;
}

// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mapping(address => mathint) ghostMvAycParamsExposureCap256 {
    init_state axiom forall address k. ghostMvAycParamsExposureCap256[k] == 0;
    axiom forall address k. ghostMvAycParamsExposureCap256[k] >= 0 && ghostMvAycParamsExposureCap256[k] <= max_uint256;
}
hook Sload uint256 val _MetaVifi.ayc.params[KEY address venue].exposureCap {
    require(VALID_VENUE(venue) || val == 0,
        "UNSAFE: a venue outside the two pinned venues is never listed, so its row reads empty");
    require(require_uint256(ghostMvAycParamsExposureCap256[venue]) == val,
        "SAFE: binds the read to the venue's remaining exposure cap");
}
hook Sstore _MetaVifi.ayc.params[KEY address venue].exposureCap uint256 val {
    require(VALID_VENUE(venue),
        "UNSAFE: no venue outside the two pinned venues is listed, so no door writes its row");
    ghostMvAycParamsExposureCap256[venue] = val;
}

// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mapping(address => mathint) ghostMvAycParamsMaxGainBps256 {
    init_state axiom forall address k. ghostMvAycParamsMaxGainBps256[k] == 0;
    axiom forall address k. ghostMvAycParamsMaxGainBps256[k] >= 0 && ghostMvAycParamsMaxGainBps256[k] <= max_uint256;
}
hook Sload uint256 val _MetaVifi.ayc.params[KEY address venue].maxGainBps {
    require(VALID_VENUE(venue) || val == 0,
        "UNSAFE: a venue outside the two pinned venues is never listed, so its row reads empty");
    require(require_uint256(ghostMvAycParamsMaxGainBps256[venue]) == val,
        "SAFE: binds the read to the venue's admitted gain");
}
hook Sstore _MetaVifi.ayc.params[KEY address venue].maxGainBps uint256 val {
    require(VALID_VENUE(venue),
        "UNSAFE: no venue outside the two pinned venues is listed, so no door writes its row");
    ghostMvAycParamsMaxGainBps256[venue] = val;
}

// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mapping(address => mathint) ghostMvAycParamsMaxAge256 {
    init_state axiom forall address k. ghostMvAycParamsMaxAge256[k] == 0;
    axiom forall address k. ghostMvAycParamsMaxAge256[k] >= 0 && ghostMvAycParamsMaxAge256[k] <= max_uint256;
}
hook Sload uint256 val _MetaVifi.ayc.params[KEY address venue].maxAge {
    require(VALID_VENUE(venue) || val == 0,
        "UNSAFE: a venue outside the two pinned venues is never listed, so its row reads empty");
    require(require_uint256(ghostMvAycParamsMaxAge256[venue]) == val,
        "SAFE: binds the read to the venue's price age limit");
}
hook Sstore _MetaVifi.ayc.params[KEY address venue].maxAge uint256 val {
    require(VALID_VENUE(venue),
        "UNSAFE: no venue outside the two pinned venues is listed, so no door writes its row");
    ghostMvAycParamsMaxAge256[venue] = val;
}

// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mapping(address => mathint) ghostMvAycParamsFreezeWindow256 {
    init_state axiom forall address k. ghostMvAycParamsFreezeWindow256[k] == 0;
    axiom forall address k.
        ghostMvAycParamsFreezeWindow256[k] >= 0
        && ghostMvAycParamsFreezeWindow256[k] <= max_uint256;
}
hook Sload uint256 val _MetaVifi.ayc.params[KEY address venue].freezeWindow {
    require(VALID_VENUE(venue) || val == 0,
        "UNSAFE: a venue outside the two pinned venues is never listed, so its row reads empty");
    require(require_uint256(ghostMvAycParamsFreezeWindow256[venue]) == val,
        "SAFE: binds the read to the venue's freeze window");
}
hook Sstore _MetaVifi.ayc.params[KEY address venue].freezeWindow uint256 val {
    require(VALID_VENUE(venue),
        "UNSAFE: no venue outside the two pinned venues is listed, so no door writes its row");
    ghostMvAycParamsFreezeWindow256[venue] = val;
}

// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mapping(address => mathint) ghostMvAycSilentSince256 {
    init_state axiom forall address k. ghostMvAycSilentSince256[k] == 0;
    axiom forall address k. ghostMvAycSilentSince256[k] >= 0 && ghostMvAycSilentSince256[k] <= max_uint256;
}
hook Sload uint256 val _MetaVifi.ayc.silentSince[KEY address venue] {
    require(VALID_VENUE(venue) || val == 0,
        "UNSAFE: a venue outside the two pinned venues is never listed, so its row reads empty");
    require(require_uint256(ghostMvAycSilentSince256[venue]) == val,
        "SAFE: binds the read to the first mark that saw the venue silent");
}
hook Sstore _MetaVifi.ayc.silentSince[KEY address venue] uint256 val {
    require(VALID_VENUE(venue),
        "UNSAFE: no venue outside the two pinned venues is listed, so no door writes its row");
    ghostMvAycSilentSince256[venue] = val;
}

// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mapping(address => mathint) ghostMvAycCapRaisedAt256 {
    init_state axiom forall address k. ghostMvAycCapRaisedAt256[k] == 0;
    axiom forall address k. ghostMvAycCapRaisedAt256[k] >= 0 && ghostMvAycCapRaisedAt256[k] <= max_uint256;
}
hook Sload uint256 val _MetaVifi.ayc.capRaisedAt[KEY address venue] {
    require(VALID_VENUE(venue) || val == 0,
        "UNSAFE: a venue outside the two pinned venues is never listed, so its row reads empty");
    require(require_uint256(ghostMvAycCapRaisedAt256[venue]) == val,
        "SAFE: binds the read to the venue's listing or last cap raise");
}
hook Sstore _MetaVifi.ayc.capRaisedAt[KEY address venue] uint256 val {
    require(VALID_VENUE(venue),
        "UNSAFE: no venue outside the two pinned venues is listed, so no door writes its row");
    ghostMvAycCapRaisedAt256[venue] = val;
}

persistent ghost mapping(address => bool) ghostMvAycClosed {
    init_state axiom forall address k. ghostMvAycClosed[k] == false;
}
hook Sload bool val _MetaVifi.ayc.closed[KEY address venue] {
    require(VALID_VENUE(venue) || !val,
        "UNSAFE: a venue outside the two pinned venues is never listed, so its row reads empty");
    require(ghostMvAycClosed[venue] == val, "SAFE: binds the read to the venue's closed flag");
}
hook Sstore _MetaVifi.ayc.closed[KEY address venue] bool val {
    require(VALID_VENUE(venue),
        "UNSAFE: no venue outside the two pinned venues is listed, so no door writes its row");
    ghostMvAycClosed[venue] = val;
}

// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mathint ghostMvAycRampInitialBps256 {
    init_state axiom ghostMvAycRampInitialBps256 == 0;
    axiom ghostMvAycRampInitialBps256 >= 0 && ghostMvAycRampInitialBps256 <= max_uint256;
}
hook Sload uint256 val _MetaVifi.ayc.ramp.initialBps {
    require(require_uint256(ghostMvAycRampInitialBps256) == val,
        "SAFE: binds the read to the ramp's largest cap at listing");
}
hook Sstore _MetaVifi.ayc.ramp.initialBps uint256 val {
    ghostMvAycRampInitialBps256 = val;
}

// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mathint ghostMvAycRampStepBps256 {
    init_state axiom ghostMvAycRampStepBps256 == 0;
    axiom ghostMvAycRampStepBps256 >= 0 && ghostMvAycRampStepBps256 <= max_uint256;
}
hook Sload uint256 val _MetaVifi.ayc.ramp.stepBps {
    require(require_uint256(ghostMvAycRampStepBps256) == val,
        "SAFE: binds the read to the ramp's largest raise in one step");
}
hook Sstore _MetaVifi.ayc.ramp.stepBps uint256 val {
    ghostMvAycRampStepBps256 = val;
}

// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mathint ghostMvAycRampCeilingBps256 {
    init_state axiom ghostMvAycRampCeilingBps256 == 0;
    axiom ghostMvAycRampCeilingBps256 >= 0 && ghostMvAycRampCeilingBps256 <= max_uint256;
}
hook Sload uint256 val _MetaVifi.ayc.ramp.ceilingBps {
    require(require_uint256(ghostMvAycRampCeilingBps256) == val, "SAFE: binds the read to the ramp's largest cap");
}
hook Sstore _MetaVifi.ayc.ramp.ceilingBps uint256 val {
    ghostMvAycRampCeilingBps256 = val;
}

// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mathint ghostMvAycRampWindow256 {
    init_state axiom ghostMvAycRampWindow256 == 0;
    axiom ghostMvAycRampWindow256 >= 0 && ghostMvAycRampWindow256 <= max_uint256;
}
hook Sload uint256 val _MetaVifi.ayc.ramp.window {
    require(require_uint256(ghostMvAycRampWindow256) == val,
        "SAFE: binds the read to the ramp's shortest time between two raises");
}
hook Sstore _MetaVifi.ayc.ramp.window uint256 val {
    ghostMvAycRampWindow256 = val;
}

persistent ghost bool ghostMvAycExemptionSpent {
    init_state axiom ghostMvAycExemptionSpent == false;
}
hook Sload bool val _MetaVifi.ayc.exemptionSpent {
    require(ghostMvAycExemptionSpent == val, "SAFE: binds the read to the spent first listing exemption");
}
hook Sstore _MetaVifi.ayc.exemptionSpent bool val {
    ghostMvAycExemptionSpent = val;
}

// --- MetaVifi Mappings ---

// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mapping(address => mathint) ghostMvAycMarked256 {
    init_state axiom forall address k. ghostMvAycMarked256[k] == 0;
    axiom forall address k. ghostMvAycMarked256[k] >= 0 && ghostMvAycMarked256[k] <= max_uint256;
}
hook Sload uint256 val _MetaVifi.aycMarked[KEY address venue] {
    require(VALID_VENUE(venue) || val == 0,
        "UNSAFE: a venue outside the two pinned venues is never listed, so its row reads empty");
    require(require_uint256(ghostMvAycMarked256[venue]) == val, "SAFE: binds the read to the venue's watermark");
}
hook Sstore _MetaVifi.aycMarked[KEY address venue] uint256 val {
    require(VALID_VENUE(venue),
        "UNSAFE: no venue outside the two pinned venues is listed, so no door writes its row");
    ghostMvAycMarked256[venue] = val;
}
