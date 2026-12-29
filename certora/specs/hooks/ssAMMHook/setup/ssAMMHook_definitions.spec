// The definitions and helper functions of the ssAMMHook valid state spec, which imports this file.

function requiressAMMHookInvariants(env e) {
    requireInvariant activeSharesSumToTheTotal(e);
    requireInvariant pendingSharesSumToTheTotal(e);
    requireInvariant lockedRowIsHeldExactlyWhileThePoolHasShares(e);
    requireInvariant poolWithoutSharesHasNoPendingShares(e);
    requireInvariant poolWithoutSharesHoldsNoCurrencyZero(e);
    requireInvariant poolWithoutSharesHoldsNoCurrencyOne(e);
    requireInvariant currencyZeroReserveIsBackedByTheHooksClaims(e);
    requireInvariant currencyOneReserveIsBackedByTheHooksClaims(e);
    requireInvariant pendingSharesCarryALock(e);
    requireInvariant currencyZeroScaleMatchesItsDecimals(e);
    requireInvariant currencyOneScaleMatchesItsDecimals(e);
    requireInvariant boundCoreHasARecordedInitializer(e);
    requireSsPoolKeyInCurrencyOrder();
    requireInvariant hookAmplificationIsPositive();
    requireInvariant currencyZeroEscrowSumsToTheTotal(e);
    requireInvariant currencyOneEscrowSumsToTheTotal(e);
}

function setupssAMMHookValidState(env e) {
    setupssAMMHook(e);
    requiressAMMHookInvariants(e);
}

function SETUP_SS(env e, env eFunc) {
    requireSameEnv(e, eFunc);
    setupssAMMHook(e);
    requireInvariant hookAmplificationIsPositive();
}

function SETUP_FULL_SS(env e, env eFunc) {
    requireSameEnv(e, eFunc);
    setupssAMMHook(e);
    requiressAMMHookInvariants(e);
}

// What the PoolManager guarantees of a pool initialization it forwards to this hook: it checks the key's order before
// the call and dispatches to the hook the key names, on behalf of the transaction's own sender.
function requireSsPoolManagerOpensAPool(address sender, address currency0, address currency1, address hooks) {
    require(hooks == _ssAMMHook, "TRUSTED: the PoolManager calls the hook its key names");
    require(to_mathint(currency0) < to_mathint(currency1),
        "TRUSTED: the PoolManager refuses a key out of currency order");
    require(sender != 0, "TRUSTED: the PoolManager forwards its own nonzero caller");
}

// The pool a swap the PoolManager forwards to this hook trades: the hook never checks the key it is handed, but the
// PoolManager swaps only an initialized pool through the hook its key names, and this hook admitted one key.
function requireSsSwapOnTheBoundPool(address currency0, address currency1, uint24 fee, int24 tickSpacing,
    address hooks) {
    require(currency0 == ghostSsPoolKeyCurrencyZero && currency1 == ghostSsPoolKeyCurrencyOne
        && to_mathint(fee) == ghostSsPoolKeyFee24 && to_mathint(tickSpacing) == ghostSsPoolKeyTickSpacing24
        && hooks == ghostSsPoolKeyHooks,
        "TRUSTED: the PoolManager swaps the one pool this hook opened");
}

// The key the PoolManager opened this hook's pool with lists its first currency below its second.
function requireSsPoolKeyInCurrencyOrder() {
    require(ghostSsPoolKeyHooks == 0
        || to_mathint(ghostSsPoolKeyCurrencyZero) < to_mathint(ghostSsPoolKeyCurrencyOne),
        "TRUSTED: the PoolManager opens only keys in currency order");
}

// The owner a withdrawal request or a book closure acts for: VifiKeeper names its own caller, and the core forwards
// it unchanged, so the locked row at the zero address is never an owner of either door.
function requireSsOwnerIsAnAccount(address owner) {
    require(owner != 0, "TRUSTED: VifiKeeper names its own caller as the owner");
}

// A withdrawal request or a book closure starts from an account's row, under the proved share sum and locked row.
function requireSsOwnerExitStart(env e, address owner) {
    requireSsOwnerIsAnAccount(owner);
    requireInvariant activeSharesSumToTheTotal(e);
    requireInvariant lockedRowIsHeldExactlyWhileThePoolHasShares(e);
}

// The share supply every exit and every deposit is priced against: active and pending shares together.
definition SS_SHARE_SUPPLY() returns mathint = ghostSsTotalShares256 + ghostSsTotalPending256;

// --- the conditions an entry goes through on, each with its own revert rule ---

// The call comes from the core the hook is bound to.
definition ssCalledByTheCore(env e) returns bool = e.msg.sender == ghostSsCore;

// No ether rides on the call. The hook's one payable entry is addLiquidity, and no rule that reads this calls it.
definition ssNoEtherSent(env e) returns bool = e.msg.value == 0;

// The owner a payout names is an address other than zero, so its salt is not the zero word.
definition ssOwnerIsNamed(address owner) returns bool = owner != 0;

// The owner holds pending shares, asked to be withdrawn.
definition ssOwnerHasSharesPending(address owner) returns bool = ghostSsPendingShares256[owner] > 0;

// The owner's commitment lock has run out at the call's time.
definition ssOwnerLockHasRun(env e, address owner) returns bool = e.block.timestamp >= ghostSsUnlockAt256[owner];

// The payout's deadline is not yet past at the call's time.
definition ssDeadlineNotPast(env e, uint256 deadline) returns bool = deadline >= e.block.timestamp;

// The hook's ERC-6909 claims on one currency, as the PoolManager's ledger holds them.
definition SS_CLAIMS_ON(address poolManager, address currency) returns mathint =
    ghostERC6909Balances128[poolManager][_ssAMMHook][require_uint256(to_mathint(currency))];
