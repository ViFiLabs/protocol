// The helper functions of the MetaVifi currency genesis valid state spec, which imports this file.

function requireMetaVifiCurrencyGenesisInvariants(env e) {
    requireInvariant listedCurrencyRegisteredForAnyId(e);
    requireInvariant registeredCurrencyListedForAnyId(e);
    requireInvariant registeredCurrencyHasThetaFloorForAnyId(e);
    requireInvariant unregisteredCurrencyNotPausedForAnyId(e);
    requireInvariant unregisteredCurrencyNotCosignedForAnyId(e);
    requireInvariant unregisteredCurrencyHasNoDefendSpendForAnyId(e);
    requireInvariant unregisteredCurrencyHasNoDefendWindowForAnyId(e);
    requireInvariant unregisteredCurrencyHasNoOtcLimitForAnyId(e);
    requireInvariant unregisteredCurrencyHasNoRetentionFloorForAnyId(e);
    requireInvariant unregisteredCurrencyHasNoRedemptionFloorForAnyId(e);
    requireInvariant unregisteredCurrencyHasNoRentIndexForAnyId(e);
    requireInvariant unregisteredCurrencyHasNoBreachRecordForAnyId(e);
    requireInvariant currencyIdsUniqueForAnyId(e);
    requireInvariant thetaFloorIsPositiveForAnyId();
}

// setupMetaVifiCurrencyGenesis is declared by the lane's neighbour layer, which every spec verifying this file
// imports; this file imports none.
function setupMetaVifiCurrencyGenesisValidState(env e) {
    setupMetaVifiCurrencyGenesis(e);
    requireMetaVifiCurrencyGenesisInvariants(e);
}

function SETUP_MV(env e, env eFunc) {
    requireSameEnv(e, eFunc);
    setupMetaVifiCurrencyGenesis(e);
}

function SETUP_FULL_MV(env e, env eFunc) {
    requireSameEnv(e, eFunc);
    setupMetaVifiCurrencyGenesis(e);
    requireMetaVifiCurrencyGenesisInvariants(e);
}
