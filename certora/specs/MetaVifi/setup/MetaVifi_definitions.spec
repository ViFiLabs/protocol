// The methods entries, definitions and helper functions of the MetaVifi valid state spec, which imports this file.

methods {
    function MetaVifiHarness.pauseMax() external returns (uint256) envfree;
    function MetaVifiHarness.rrMax() external returns (uint256) envfree;
}

// The invariants leaving out this door hold on every call but registerCurrency.
// UNSAFE: the first registration is out of scene; the genesis scene runs a later one for some of these rules only
definition REGISTRATION_DOOR_MV(method f) returns bool =
    f.selector == sig:registerCurrency(bytes32, DataTypes.Currency, GenesisMath.Genesis, uint256).selector;

// The USDC books of the registered currency: its fiat escrow, hub, vault fee and rent books.
definition MV_REGISTERED_USDC_BOOKS() returns mathint =
    ghostMvCurrencyIdsLength > 0
        ? ghostMvOneCurrencySU256 + ghostMvOneCurrencyHU256 + ghostMvOneCurrencyQU256 + ghostMvOneCurrencyBU256
        : 0;

// The token's bounded holder at position i holds none of it unless it is the core or the PoolManager.
definition MV_HOLDER_HOLDS_NONE(address token, mathint i, address core, address pm) returns bool =
    ghostErc20AccountsValues[token][i] == core || ghostErc20AccountsValues[token][i] == pm
    || ghostERC20Balances128[token][ghostErc20AccountsValues[token][i]] == 0;

definition MV_HELD_ONLY_BY(address token, address core, address pm) returns bool =
    MV_HOLDER_HOLDS_NONE(token, 0, core, pm) && MV_HOLDER_HOLDS_NONE(token, 1, core, pm)
    && MV_HOLDER_HOLDS_NONE(token, 2, core, pm) && MV_HOLDER_HOLDS_NONE(token, 3, core, pm)
    && MV_HOLDER_HOLDS_NONE(token, 4, core, pm);

definition MV_FREEZE_WITHIN(address venue, mathint longest) returns bool =
    ghostMvAycListed[venue] => ghostMvAycParamsFreezeWindow256[venue] <= longest;

function requireMetaVifiInvariants(env e) {
    requireInvariant reservationWithinFloat(e);
    requireInvariant custodySlackNonNegative(e);
    requireInvariant liveHeadroomNonNegative(e);
    requireInvariant redemptionSupplyIsPositionPlusParked(e);
    requireInvariant parkedFiatHeld(e);
    requireInvariant redemptionHeldOnlyByCoreAndPool(e);
    requireInvariant poolRedemptionIsPosition(e);
    requireInvariant terminatedHasLockedRate(e);
    requireInvariant lockedRateImpliesTerminated(e);
    requireInvariant terminatedHasNoParkedRedemption(e);
    requireInvariant terminatedHasNoHub(e);
    requireInvariant terminatedHasNoVaultFees(e);
    requireInvariant listedCurrencyRegistered(e);
    requireInvariant registeredCurrencyListed(e);
    requireInvariant otcRetentionFloorWithinOne(e);
    requireInvariant otcRedemptionFloorWithinOne(e);
    requireInvariant registeredCurrencyHasThetaFloorWithFloorHeld(e);
    requireInvariant globalPauseCopiesAgree(e);
    requireInvariant globalPauseWithinLongestPause(e);
    requireInvariant currencyPauseWithinLongestPause(e);
    requireInvariant globalPauseAboveEnvFloor(e);
    requireInvariant currencyPauseAboveEnvFloor(e);
    requireInvariant cosignNotAfterNow(e);
    requireInvariant cosignAboveEnvFloor(e);
    requireInvariant defendWindowStartNotAfterNow(e);
    requireInvariant defendWindowStartAboveEnvFloor(e);
    requireInvariant belowFloorImpliesOpenBreach(e);
    requireInvariant noBreachRecordHasNoStretchStart(e);
    requireInvariant noBreachRecordHasNoHeldStart(e);
    requireInvariant noBreachRecordHasNoTimeBelow(e);
    requireInvariant noBreachRecordHasNoPausedTime(e);
    requireInvariant noBreachRecordHasNoPauseStart(e);
    requireInvariant unsettledPauseStartIffBelowFloor(e);
    requireInvariant breachStartNotAfterHeldStart(e);
    requireInvariant heldStartNotAfterStretchStart(e);
    requireInvariant stretchStartNotAfterNow(e);
    requireInvariant pauseStartNotBeforeStretchStart(e);
    requireInvariant pauseStartNotAfterNow(e);
    requireInvariant breachRecordAboveEnvFloor(e);
    requireInvariant thetaClockPausedTimeWithinOpenStretch(e);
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
    requireInvariant listedVenueRaiseStampAboveEnvFloor(e);
    requireInvariant venueRaiseStampNotAfterNow(e);
    requireInvariant venueSilenceNotAfterNow(e);
    requireInvariant listedVenueImpliesExemptionSpent(e);
    requireInvariant rampInitialCapPositive(e);
    requireInvariant rampInitialCapWithinCompiledMaximum(e);
    requireInvariant rampStepPositive(e);
    requireInvariant rampStepWithinCompiledMaximum(e);
    requireInvariant rampCeilingAtLeastInitialCap(e);
    requireInvariant rampCeilingWithinCompiledMaximum(e);
    requireInvariant rampWindowAtLeastOneDay(e);
    requireInvariant unregisteredCurrencyNotPaused(e);
    requireInvariant unregisteredCurrencyNotCosigned(e);
    requireInvariant unregisteredCurrencyHasNoDefendSpend(e);
    requireInvariant unregisteredCurrencyHasNoDefendWindow(e);
    requireInvariant unregisteredCurrencyHasNoOtcLimit(e);
    requireInvariant unregisteredCurrencyHasNoRetentionFloor(e);
    requireInvariant unregisteredCurrencyHasNoRedemptionFloor(e);
    requireInvariant unregisteredCurrencyHasNoRentIndex(e);
    requireInvariant unregisteredCurrencyHasNoBreachRecord(e);
    requireInvariant thetaFloorIsPositive();
    requireInvariant rrMaxAtLeastPar();
}

// setupMetaVifiNeighbours is declared by the neighbour layer every spec verifying this file imports (models in a solo
// scene, the linked neighbour's pins in a joint scene); this file imports neither.
function setupMetaVifiValidState(env e) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();
    requireMetaVifiInvariants(e);
}

// The floor and the id fold without the registration pin, so an invariant over an unregistered row keeps the empty
// registry in its induction; before a registration only the neighbours no currency names are bound.
function setupMetaVifiCore(env e) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyIdFold();
    if (ghostMvOneCurrencyFt != 0) {
        setupMetaVifiNeighbours();
    } else {
        setupMetaVifiCoreNeighbours();
    }
}

function SETUP_MV(env e, env eFunc) {
    requireSameEnv(e, eFunc);
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();
}

function SETUP_CORE_MV(env e, env eFunc) {
    requireSameEnv(e, eFunc);
    setupMetaVifiCore(e);
}

function SETUP_FULL_MV(env e, env eFunc) {
    requireSameEnv(e, eFunc);
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();
    requireMetaVifiInvariants(e);
}
