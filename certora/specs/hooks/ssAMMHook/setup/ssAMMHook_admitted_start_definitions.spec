// The ssAMM hook's binding, pool key and pool book as its writers leave them, for every admitted run with the hook.

methods {
    function ssAMMHookHarness.commitmentLock() external returns (uint256) envfree;
}

// SAFE: retyped SSAMM_MAX_COMMITMENT_LOCK (90 days) of ssAMMHook.sol, which exposes no getter
definition MAX_COMMITMENT_LOCK_SS_CVL() returns mathint = 7776000;

// What the hook's writers and v4's dispatch hold, read on the storage mirrors; the booked invariants come with the
// valid-state setup, the call's premises with requireSsAMMHookAdmittedCall, and the rent bound in a file of its own.
function requireSsAMMHookAdmittedStart() {
    requireSsKeyNamesThisHookOrNone();
    requireSsUnboundHookHoldsNothing();
    requireSsBoundKeyAsV4Admits();
    requireSsBoundKeyLegsAreTokens();
    requireSsUnboundCoreHoldsAnEmptyPool();
    requireSsPoolManagerTransientsEmpty();
    requireSsWiredAsDeployed();
    requireSsBoundLockAtTheFactoryFloor();
    requireSsBoundLockAtTheFactoryCeiling();
}

// The premises on the call's env: a sender off address zero, and every recorded lock within one commitment.
function requireSsAMMHookAdmittedCall(env e) {
    requireSsCallFromAnAccount(e);
    requireSsLocksWithinOneCommitment(e);
}

// v4's PoolManager calls key.hooks on every dispatch, and _beforeInitialize stores the key it is handed, so the key
// the hook holds names the hook itself once bound, and no hook before.
function requireSsKeyNamesThisHookOrNone() {
    require(ghostSsPoolKeyHooks == 0 || ghostSsPoolKeyHooks == _ssAMMHook,
        "TRUSTED: v4's PoolManager dispatches to key.hooks, so a pool key bound to this hook names it");
}

// The constructor writes none of the binding, and _beforeInitialize writes the key, both scales and the initializer
// in one call, so a hook it has not bound holds all of them at zero.
function requireSsUnboundHookHoldsNothing() {
    require(ghostSsPoolKeyHooks == 0 => ghostSsPoolKeyCurrencyZero == 0 && ghostSsPoolKeyCurrencyOne == 0
            && ghostSsPoolKeyFee24 == 0 && ghostSsPoolKeyTickSpacing24 == 0
            && ghostSsWadScaleZero64 == 0 && ghostSsWadScaleOne64 == 0 && ghostSsInitializer == 0,
        "SAFE: _beforeInitialize writes the key, both scales and the initializer at once, the constructor none");
}

// v4's initialize refuses an unsorted pair, a spacing outside 1 to 32767 and a fee above the cap that is not the
// dynamic flag before it calls the hook, so a bound key is one v4 admits.
function requireSsBoundKeyAsV4Admits() {
    require(ghostSsPoolKeyHooks != 0 => to_mathint(ghostSsPoolKeyCurrencyZero) < to_mathint(ghostSsPoolKeyCurrencyOne)
            && ghostSsPoolKeyTickSpacing24 >= 1 && ghostSsPoolKeyTickSpacing24 <= 32767
            && (ghostSsPoolKeyFee24 <= 1000000 || ghostSsPoolKeyFee24 == 8388608),
        "TRUSTED: v4's initialize checks currency order, spacing range and fee before it calls the hook");
}

// _beforeInitialize reads wadScale of both legs, which calls decimals() on each, and address zero has no code to
// answer, so a bound key's first leg, and the larger second, are tokens.
function requireSsBoundKeyLegsAreTokens() {
    require(ghostSsPoolKeyHooks != 0 => ghostSsPoolKeyCurrencyZero != 0,
        "SAFE: _beforeInitialize calls decimals() on both legs, and address zero has no code to answer it");
}

// Every share and reserve writer but a swap admits only the core, and a swap needs both reserves, so while no core
// is bound the pool holds no share, no pending share and no reserve; no transaction comes from address zero.
function requireSsUnboundCoreHoldsAnEmptyPool() {
    require(ghostSsCore == 0 => ghostSsTotalShares256 == 0 && ghostSsTotalPending256 == 0
            && ghostSsReserveZero128 == 0 && ghostSsReserveOne128 == 0
            && (forall address o. ghostSsShares256[o] == 0 && ghostSsPendingShares256[o] == 0),
        "SAFE: only the core moves shares and reserves, a swap needs both reserves, and no caller is address zero");
}

// v4's PoolManager keeps account deltas and the synced currency in transient storage, which is empty at a
// transaction's start; the unlock flag stays with the scene's setup, as the hook's doors run inside an unlock.
function requireSsPoolManagerTransientsEmpty() {
    address pm = _ssAMMHook.poolManager();
    require((forall address c. ghostPoolManagerCurrencyDelta[pm][_ssAMMHook][c] == 0)
            && ghostPoolManagerSyncedCurrency[pm] == 0 && ghostPoolManagerSyncedReserves256[pm] == 0,
        "SAFE: the PoolManager's deltas and sync are transient storage, empty at a transaction's start");
}

// The PoolManager is a constructor input and a bound key's legs are the factory's tokens, both taken as given; a
// precompile or a contract the run file lists in SS_START_SCENE_CONTRACT is neither.
function requireSsWiredAsDeployed() {
    address pm = _ssAMMHook.poolManager();
    require(to_mathint(pm) > 255 && !SS_START_SCENE_CONTRACT(pm),
        "TRUSTED: the deployment wires the hook to v4's PoolManager, no precompile or other contract of the scene");
    require(ghostSsPoolKeyHooks == 0
        || (to_mathint(ghostSsPoolKeyCurrencyZero) > 255 && !SS_START_SCENE_CONTRACT(ghostSsPoolKeyCurrencyZero)
            && to_mathint(ghostSsPoolKeyCurrencyOne) > 255 && !SS_START_SCENE_CONTRACT(ghostSsPoolKeyCurrencyOne)),
        "TRUSTED: the factory keys the pool on its two tokens, no precompile or other contract of the scene");
}

// The factory reads the hook's lock and refuses one under a day before it keys the pool, so a bound hook's lock is a
// day or more; an unbound hook's lock is left free.
function requireSsBoundLockAtTheFactoryFloor() {
    require(ghostSsPoolKeyHooks == 0 || _ssAMMHook.commitmentLock() >= MIN_COMMITMENT_LOCK_SS_CVL(),
        "TRUSTED: the factory refuses a lock under a day");
}

// The factory refuses a lock over 90 days before it keys the pool, so a bound hook's lock is 90 days or less; an
// unbound hook's lock is left free.
function requireSsBoundLockAtTheFactoryCeiling() {
    require(ghostSsPoolKeyHooks == 0 || _ssAMMHook.commitmentLock() <= MAX_COMMITMENT_LOCK_SS_CVL(),
        "TRUSTED: the factory refuses a lock over 90 days");
}

// No transaction is signed from address zero, which bindCurrency's initializer check and the core gate rely on.
function requireSsCallFromAnAccount(env e) {
    require(e.msg.sender != 0, "SAFE: no transaction comes from address zero");
}

// requestRemoveLiquidity records a lock of the call's time plus commitmentLock, and chain time does not go back, so
// every recorded lock lies between one commitment and one commitment past the call.
function requireSsLocksWithinOneCommitment(env e) {
    mathint lock = _ssAMMHook.commitmentLock();
    require(forall address o. ghostSsUnlockAt256[o] != 0
            => ghostSsUnlockAt256[o] >= lock && ghostSsUnlockAt256[o] <= e.block.timestamp + lock,
        "SAFE: requestRemoveLiquidity sets unlockAt to its time plus commitmentLock, and time does not go back");
}
