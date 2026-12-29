using ssAMMHookHarness as _ssAMMHook;

definition SS_MIN_INT24() returns mathint = -8388608;
definition SS_MAX_INT24() returns mathint = 8388607;

// --- Slot 0: _poolKey.currency0 ---

persistent ghost address ghostSsPoolKeyCurrencyZero {
    init_state axiom ghostSsPoolKeyCurrencyZero == 0;
}

hook Sload ssAMMHookHarness.Currency val _ssAMMHook._poolKey.currency0 {
    require(ghostSsPoolKeyCurrencyZero == val, "SAFE: binds the read to the first currency of the pool key");
}

hook Sstore _ssAMMHook._poolKey.currency0 ssAMMHookHarness.Currency val {
    ghostSsPoolKeyCurrencyZero = val;
}

// --- Slot 1: { _poolKey.currency1, _poolKey.fee, _poolKey.tickSpacing } ---

persistent ghost address ghostSsPoolKeyCurrencyOne {
    init_state axiom ghostSsPoolKeyCurrencyOne == 0;
}

hook Sload ssAMMHookHarness.Currency val _ssAMMHook._poolKey.currency1 {
    require(ghostSsPoolKeyCurrencyOne == val, "SAFE: binds the read to the second currency of the pool key");
}

hook Sstore _ssAMMHook._poolKey.currency1 ssAMMHookHarness.Currency val {
    ghostSsPoolKeyCurrencyOne = val;
}

// SAFE: the axioms restate the width of the uint24 field this ghost mirrors.
persistent ghost mathint ghostSsPoolKeyFee24 {
    init_state axiom ghostSsPoolKeyFee24 == 0;
    axiom ghostSsPoolKeyFee24 >= 0 && ghostSsPoolKeyFee24 <= max_uint24;
}

hook Sload uint24 val _ssAMMHook._poolKey.fee {
    require(require_uint24(ghostSsPoolKeyFee24) == val, "SAFE: binds the read to the fee of the pool key");
}

hook Sstore _ssAMMHook._poolKey.fee uint24 val {
    ghostSsPoolKeyFee24 = val;
}

// SAFE: the axioms restate the width of the int24 field this ghost mirrors.
persistent ghost mathint ghostSsPoolKeyTickSpacing24 {
    init_state axiom ghostSsPoolKeyTickSpacing24 == 0;
    axiom ghostSsPoolKeyTickSpacing24 >= SS_MIN_INT24() && ghostSsPoolKeyTickSpacing24 <= SS_MAX_INT24();
}

hook Sload int24 val _ssAMMHook._poolKey.tickSpacing {
    require(ghostSsPoolKeyTickSpacing24 == to_mathint(val), "SAFE: binds the read to the tick spacing of the pool key");
}

hook Sstore _ssAMMHook._poolKey.tickSpacing int24 val {
    ghostSsPoolKeyTickSpacing24 = to_mathint(val);
}

// --- Slot 2: _poolKey.hooks ---

persistent ghost address ghostSsPoolKeyHooks {
    init_state axiom ghostSsPoolKeyHooks == 0;
}

hook Sload address val _ssAMMHook._poolKey.hooks {
    require(ghostSsPoolKeyHooks == val, "SAFE: binds the read to the hook the pool key names");
}

hook Sstore _ssAMMHook._poolKey.hooks address val {
    ghostSsPoolKeyHooks = val;
}

// --- Slot 3: { wadScale0, wadScale1, reserve0 } ---

// SAFE: the axioms restate the width of the uint64 field this ghost mirrors.
persistent ghost mathint ghostSsWadScaleZero64 {
    init_state axiom ghostSsWadScaleZero64 == 0;
    axiom ghostSsWadScaleZero64 >= 0 && ghostSsWadScaleZero64 <= max_uint64;
}

hook Sload uint64 val _ssAMMHook.wadScale0 {
    require(require_uint64(ghostSsWadScaleZero64) == val, "SAFE: binds the read to the frozen scale of the first leg");
}

hook Sstore _ssAMMHook.wadScale0 uint64 val {
    ghostSsWadScaleZero64 = val;
}

// SAFE: the axioms restate the width of the uint64 field this ghost mirrors.
persistent ghost mathint ghostSsWadScaleOne64 {
    init_state axiom ghostSsWadScaleOne64 == 0;
    axiom ghostSsWadScaleOne64 >= 0 && ghostSsWadScaleOne64 <= max_uint64;
}

hook Sload uint64 val _ssAMMHook.wadScale1 {
    require(require_uint64(ghostSsWadScaleOne64) == val, "SAFE: binds the read to the frozen scale of the second leg");
}

hook Sstore _ssAMMHook.wadScale1 uint64 val {
    ghostSsWadScaleOne64 = val;
}

// SAFE: the axioms restate the width of the uint128 field this ghost mirrors.
persistent ghost mathint ghostSsReserveZero128 {
    init_state axiom ghostSsReserveZero128 == 0;
    axiom ghostSsReserveZero128 >= 0 && ghostSsReserveZero128 <= max_uint128;
}

hook Sload uint128 val _ssAMMHook.reserve0 {
    require(require_uint128(ghostSsReserveZero128) == val, "SAFE: binds the read to the reserve of the first leg");
}

hook Sstore _ssAMMHook.reserve0 uint128 val {
    ghostSsReserveZero128 = val;
}

// --- Slot 4: reserve1 ---

// SAFE: the axioms restate the width of the uint128 field this ghost mirrors.
persistent ghost mathint ghostSsReserveOne128 {
    init_state axiom ghostSsReserveOne128 == 0;
    axiom ghostSsReserveOne128 >= 0 && ghostSsReserveOne128 <= max_uint128;
}

hook Sload uint128 val _ssAMMHook.reserve1 {
    require(require_uint128(ghostSsReserveOne128) == val, "SAFE: binds the read to the reserve of the second leg");
}

hook Sstore _ssAMMHook.reserve1 uint128 val {
    ghostSsReserveOne128 = val;
}

// --- Slot 5: totalShares ---

// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mathint ghostSsTotalShares256 {
    init_state axiom ghostSsTotalShares256 == 0;
    axiom ghostSsTotalShares256 >= 0 && ghostSsTotalShares256 <= max_uint256;
}

hook Sload uint256 val _ssAMMHook.totalShares {
    require(require_uint256(ghostSsTotalShares256) == val, "SAFE: binds the read to the active shares in total");
}

hook Sstore _ssAMMHook.totalShares uint256 val {
    ghostSsTotalShares256 = val;
}

// --- Slot 6: shares ---

// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mapping(address => mathint) ghostSsShares256 {
    init_state axiom forall address o. ghostSsShares256[o] == 0;
    // The sum over every owner is its own value, which the per owner axiom does not pin at the start.
    init_state axiom (usum address o. ghostSsShares256[o]) == 0;
    axiom forall address o. ghostSsShares256[o] >= 0 && ghostSsShares256[o] <= max_uint256;
}

hook Sload uint256 val _ssAMMHook.shares[KEY address o] {
    require(require_uint256(ghostSsShares256[o]) == val, "SAFE: binds the read to the owner's active shares");
}

hook Sstore _ssAMMHook.shares[KEY address o] uint256 val {
    ghostSsShares256[o] = val;
}

// Every owner, the locked row at address(0) included: the rows are summed over all addresses, no holder set.
definition SS_SHARES_SUM() returns mathint = (usum address o. ghostSsShares256[o]);

// --- Slot 7: metaVifi ---

persistent ghost address ghostSsCore {
    init_state axiom ghostSsCore == 0;
}

hook Sload address val _ssAMMHook.metaVifi {
    require(ghostSsCore == val, "SAFE: binds the read to the core the hook is bound to");
}

hook Sstore _ssAMMHook.metaVifi address val {
    ghostSsCore = val;
}

// --- Slot 8: currencyId ---

persistent ghost bytes32 ghostSsCurrencyId {
    init_state axiom ghostSsCurrencyId == to_bytes32(0);
}

hook Sload bytes32 val _ssAMMHook.currencyId {
    require(ghostSsCurrencyId == val, "SAFE: binds the read to the bound currency id");
}

hook Sstore _ssAMMHook.currencyId bytes32 val {
    ghostSsCurrencyId = val;
}

// --- Slot 9: initializer ---

persistent ghost address ghostSsInitializer {
    init_state axiom ghostSsInitializer == 0;
}

hook Sload address val _ssAMMHook.initializer {
    require(ghostSsInitializer == val, "SAFE: binds the read to the address that initialized the pool");
}

hook Sstore _ssAMMHook.initializer address val {
    ghostSsInitializer = val;
}

// --- Slot 10: rentDebtOf ---

// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mapping(address => mathint) ghostSsRentDebtOf256 {
    init_state axiom forall address o. ghostSsRentDebtOf256[o] == 0;
    axiom forall address o. ghostSsRentDebtOf256[o] >= 0 && ghostSsRentDebtOf256[o] <= max_uint256;
}

hook Sload uint256 val _ssAMMHook.rentDebtOf[KEY address o] {
    require(require_uint256(ghostSsRentDebtOf256[o]) == val, "SAFE: binds the read to the owner's rent debt");
}

hook Sstore _ssAMMHook.rentDebtOf[KEY address o] uint256 val {
    ghostSsRentDebtOf256[o] = val;
}

// --- Slot 11: rentPendingOf ---

// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mapping(address => mathint) ghostSsRentPendingOf256 {
    init_state axiom forall address o. ghostSsRentPendingOf256[o] == 0;
    axiom forall address o. ghostSsRentPendingOf256[o] >= 0 && ghostSsRentPendingOf256[o] <= max_uint256;
}

hook Sload uint256 val _ssAMMHook.rentPendingOf[KEY address o] {
    require(require_uint256(ghostSsRentPendingOf256[o]) == val,
        "SAFE: binds the read to the owner's rent earned and not yet paid");
}

hook Sstore _ssAMMHook.rentPendingOf[KEY address o] uint256 val {
    ghostSsRentPendingOf256[o] = val;
}

definition SS_RENT_PENDING_SUM() returns mathint = (usum address o. ghostSsRentPendingOf256[o]);

// --- Slot 12: pendingShares ---

// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mapping(address => mathint) ghostSsPendingShares256 {
    init_state axiom forall address o. ghostSsPendingShares256[o] == 0;
    // The sum over every owner is its own value, which the per owner axiom does not pin at the start.
    init_state axiom (usum address o. ghostSsPendingShares256[o]) == 0;
    axiom forall address o. ghostSsPendingShares256[o] >= 0 && ghostSsPendingShares256[o] <= max_uint256;
}

hook Sload uint256 val _ssAMMHook.pendingShares[KEY address o] {
    require(require_uint256(ghostSsPendingShares256[o]) == val, "SAFE: binds the read to the owner's pending shares");
}

hook Sstore _ssAMMHook.pendingShares[KEY address o] uint256 val {
    ghostSsPendingShares256[o] = val;
}

definition SS_PENDING_SHARES_SUM() returns mathint = (usum address o. ghostSsPendingShares256[o]);

// --- Slot 13: unlockAt ---

// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mapping(address => mathint) ghostSsUnlockAt256 {
    init_state axiom forall address o. ghostSsUnlockAt256[o] == 0;
    axiom forall address o. ghostSsUnlockAt256[o] >= 0 && ghostSsUnlockAt256[o] <= max_uint256;
}

hook Sload uint256 val _ssAMMHook.unlockAt[KEY address o] {
    require(require_uint256(ghostSsUnlockAt256[o]) == val,
        "SAFE: binds the read to the end of the owner's commitment lock");
}

hook Sstore _ssAMMHook.unlockAt[KEY address o] uint256 val {
    ghostSsUnlockAt256[o] = val;
}

// --- Slot 14: totalPending ---

// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mathint ghostSsTotalPending256 {
    init_state axiom ghostSsTotalPending256 == 0;
    axiom ghostSsTotalPending256 >= 0 && ghostSsTotalPending256 <= max_uint256;
}

hook Sload uint256 val _ssAMMHook.totalPending {
    require(require_uint256(ghostSsTotalPending256) == val, "SAFE: binds the read to the pending shares in total");
}

hook Sstore _ssAMMHook.totalPending uint256 val {
    ghostSsTotalPending256 = val;
}

// --- Slot 15: escrow0Of ---

// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mapping(address => mathint) ghostSsEscrowZeroOf256 {
    init_state axiom forall address o. ghostSsEscrowZeroOf256[o] == 0;
    // The sum over every owner is its own value, which the per owner axiom does not pin at the start.
    init_state axiom (usum address o. ghostSsEscrowZeroOf256[o]) == 0;
    axiom forall address o. ghostSsEscrowZeroOf256[o] >= 0 && ghostSsEscrowZeroOf256[o] <= max_uint256;
}

hook Sload uint256 val _ssAMMHook.escrow0Of[KEY address o] {
    require(require_uint256(ghostSsEscrowZeroOf256[o]) == val,
        "SAFE: binds the read to the owner's escrowed first leg");
}

hook Sstore _ssAMMHook.escrow0Of[KEY address o] uint256 val {
    ghostSsEscrowZeroOf256[o] = val;
}

definition SS_ESCROW_ZERO_SUM() returns mathint = (usum address o. ghostSsEscrowZeroOf256[o]);

// --- Slot 16: escrow1Of ---

// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mapping(address => mathint) ghostSsEscrowOneOf256 {
    init_state axiom forall address o. ghostSsEscrowOneOf256[o] == 0;
    // The sum over every owner is its own value, which the per owner axiom does not pin at the start.
    init_state axiom (usum address o. ghostSsEscrowOneOf256[o]) == 0;
    axiom forall address o. ghostSsEscrowOneOf256[o] >= 0 && ghostSsEscrowOneOf256[o] <= max_uint256;
}

hook Sload uint256 val _ssAMMHook.escrow1Of[KEY address o] {
    require(require_uint256(ghostSsEscrowOneOf256[o]) == val,
        "SAFE: binds the read to the owner's escrowed second leg");
}

hook Sstore _ssAMMHook.escrow1Of[KEY address o] uint256 val {
    ghostSsEscrowOneOf256[o] = val;
}

definition SS_ESCROW_ONE_SUM() returns mathint = (usum address o. ghostSsEscrowOneOf256[o]);

// --- Slot 17: { escrowTotal0, escrowTotal1 } ---

// SAFE: the axioms restate the width of the uint128 field this ghost mirrors.
persistent ghost mathint ghostSsEscrowTotalZero128 {
    init_state axiom ghostSsEscrowTotalZero128 == 0;
    axiom ghostSsEscrowTotalZero128 >= 0 && ghostSsEscrowTotalZero128 <= max_uint128;
}

hook Sload uint128 val _ssAMMHook.escrowTotal0 {
    require(require_uint128(ghostSsEscrowTotalZero128) == val,
        "SAFE: binds the read to the escrowed first leg in total");
}

hook Sstore _ssAMMHook.escrowTotal0 uint128 val {
    ghostSsEscrowTotalZero128 = val;
}

// SAFE: the axioms restate the width of the uint128 field this ghost mirrors.
persistent ghost mathint ghostSsEscrowTotalOne128 {
    init_state axiom ghostSsEscrowTotalOne128 == 0;
    axiom ghostSsEscrowTotalOne128 >= 0 && ghostSsEscrowTotalOne128 <= max_uint128;
}

hook Sload uint128 val _ssAMMHook.escrowTotal1 {
    require(require_uint128(ghostSsEscrowTotalOne128) == val,
        "SAFE: binds the read to the escrowed second leg in total");
}

hook Sstore _ssAMMHook.escrowTotal1 uint128 val {
    ghostSsEscrowTotalOne128 = val;
}
