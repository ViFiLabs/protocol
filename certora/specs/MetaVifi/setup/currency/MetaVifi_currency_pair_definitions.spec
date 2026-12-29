// The definitions and helper functions of the MetaVifi currency pair valid state spec, which imports this file.

// The invariants leaving out this door hold on every call but registerCurrency.
// UNSAFE: the first registration is out of scene; on this lane both ids are registered and a third push is past the cap
definition REGISTRATION_DOOR_MV(method f) returns bool =
    f.selector == sig:registerCurrency(bytes32, DataTypes.Currency, GenesisMath.Genesis, uint256).selector;

// The hub moves: the reserved-float and USDC cover invariants take them only in the run where their code runs.
// UNSAFE: on this lane the keyed AirlockLib model answers pushToHub and pullFromHub with a free float, no hub book
definition HUB_MOVE_DOOR_MV(method f) returns bool =
    f.selector == sig:pushToHub(bytes32, uint256).selector
        || f.selector == sig:pullFromHub(bytes32, uint256).selector;

definition MV_ROW_USDC_BOOKS(bytes32 id) returns mathint =
    ghostMvCurrencySU256[id] + ghostMvCurrencyHU256[id] + ghostMvCurrencyQU256[id] + ghostMvCurrencyBU256[id];

// The USDC books of every registered currency: registry rows 0 and 1 under its length.
definition MV_REGISTRY_USDC_BOOKS() returns mathint =
    (ghostMvCurrencyIdsLength > 0 ? MV_ROW_USDC_BOOKS(ghostMvCurrencyIdsElements[0]) : 0)
    + (ghostMvCurrencyIdsLength > 1 ? MV_ROW_USDC_BOOKS(ghostMvCurrencyIdsElements[1]) : 0);

// The token's bounded holder at position i holds none of it unless it is the core or the PoolManager.
definition MV_HOLDER_HOLDS_NONE(address token, mathint i, address core, address pm) returns bool =
    ghostErc20AccountsValues[token][i] == core || ghostErc20AccountsValues[token][i] == pm
    || ghostERC20Balances128[token][ghostErc20AccountsValues[token][i]] == 0;

definition MV_HELD_ONLY_BY(address token, address core, address pm) returns bool =
    MV_HOLDER_HOLDS_NONE(token, 0, core, pm) && MV_HOLDER_HOLDS_NONE(token, 1, core, pm)
    && MV_HOLDER_HOLDS_NONE(token, 2, core, pm) && MV_HOLDER_HOLDS_NONE(token, 3, core, pm)
    && MV_HOLDER_HOLDS_NONE(token, 4, core, pm);

definition MV_ROW_HELD_ONLY_BY(bytes32 id, address core, address pm) returns bool =
    ghostMvCurrencyFt[id] != 0 => MV_HELD_ONLY_BY(ghostMvCurrencyRt[id], core, pm);

definition MV_ROW_POOL_HOLDS_POSITION(bytes32 id, address pm) returns bool =
    ghostMvCurrencyFt[id] != 0 => ghostERC20Balances128[ghostMvCurrencyRt[id]][pm] == ghostMvCurrencyXR256[id];

function requireMetaVifiCurrencyPairInvariants(env e) {
    requireInvariant reservationWithinFloatAcrossCurrencies(e);
    requireInvariant custodySlackNonNegativeAcrossCurrencies(e);
    requireInvariant liveHeadroomNonNegativeForEachCurrency(e);
    requireInvariant redemptionSupplyIsPositionPlusParkedForEachCurrency(e);
    requireInvariant parkedFiatHeldForEachCurrency(e);
    requireInvariant redemptionHeldOnlyByCoreAndPoolForEachCurrency(e);
    requireInvariant poolRedemptionIsPositionForEachCurrency(e);
    requireInvariant terminatedHasLockedRateForEachCurrency(e);
    requireInvariant lockedRateImpliesTerminatedForEachCurrency(e);
    requireInvariant terminatedHasNoParkedRedemptionForEachCurrency(e);
    requireInvariant terminatedHasNoHubForEachCurrency(e);
    requireInvariant terminatedHasNoVaultFeesForEachCurrency(e);
}

// setupMetaVifiNeighbours is declared by the neighbour layer every spec verifying this file imports; this file
// imports none.
function setupMetaVifiCurrencyPairValidState(env e) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();
    requireMetaVifiCurrencyPairInvariants(e);
}

function SETUP_MV(env e, env eFunc) {
    requireSameEnv(e, eFunc);
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();
}

function SETUP_FULL_MV(env e, env eFunc) {
    requireSameEnv(e, eFunc);
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();
    requireMetaVifiCurrencyPairInvariants(e);
}
