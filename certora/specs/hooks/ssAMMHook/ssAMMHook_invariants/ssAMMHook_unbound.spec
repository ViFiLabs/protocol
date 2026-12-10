// Opening the pool and binding the hook: who may, which openings fail, what stays frozen after. Own file: its own bind mode setup.

import "ssAMMHook_valid_state.spec";
import "../setup/ssAMMHook_solo.spec";
import "../setup/ssAMMHook_unbound_definitions.spec";

// The scene's neighbour models, bound at every setup.
override function setupssAMMHookModels() {
    setupssAMMHookNeighbours();
}

// SCOPE: the binding state is free, so a hook before initialize, before bindCurrency and bound all start here
override function setupssAMMHookBindMode() {
}

// The binding pack, proved here through the first write of beforeInitialize and bindCurrency.
use invariant currencyZeroScaleMatchesItsDecimals;
use invariant currencyOneScaleMatchesItsDecimals;
use invariant boundCoreHasARecordedInitializer;

// --- valid_state ---

// SS-VS-17: an unbound stable pool hook holds no shares, no pending shares, no rent debt and no pending rent.
invariant unboundHookHoldsNoSharesNoPendingSharesNoRentDebtAndNoPendingRent(env e)
    ghostSsCore == 0 => (ghostSsTotalShares256 == 0 && ghostSsTotalPending256 == 0
        && (forall address o. ghostSsShares256[o] == 0 && ghostSsPendingShares256[o] == 0
            && ghostSsRentDebtOf256[o] == 0 && ghostSsRentPendingOf256[o] == 0))
filtered { f -> !EXCLUDED_FUNCTION_SS(f) } { preserved with (env eFunc) { SETUP_SS(e, eFunc); } }

// --- variable_transitions ---

// SS-VT-06: once the stable pool is open, no call moves the scale frozen for its first currency.
rule vtSsFirstScaleIsWrittenOnlyWhileThePoolIsUnset(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_SS(f) } {
    setupssAMMHook(e);

    bool opened = ghostSsPoolKeyHooks != 0;
    mathint scaleBefore = ghostSsWadScaleZero64;

    f(e, args);

    assert(opened => ghostSsWadScaleZero64 == scaleBefore, "currency0's decimal scale never changes after opening");
}

// SS-VT-07: once the stable pool is open, no call moves the scale frozen for its second currency.
rule vtSsSecondScaleIsWrittenOnlyWhileThePoolIsUnset(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_SS(f) } {
    setupssAMMHook(e);

    bool opened = ghostSsPoolKeyHooks != 0;
    mathint scaleBefore = ghostSsWadScaleOne64;

    f(e, args);

    assert(opened => ghostSsWadScaleOne64 == scaleBefore, "currency1's decimal scale never changes after opening");
}

// SS-VT-08: once the stable pool is open, no call moves the address recorded as its initializer.
rule vtSsInitializerIsWrittenOnlyWhileThePoolIsUnset(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_SS(f) } {
    setupssAMMHook(e);

    bool opened = ghostSsPoolKeyHooks != 0;
    address initializerBefore = ghostSsInitializer;

    f(e, args);

    assert(opened => ghostSsInitializer == initializerBefore, "the opener of the pool is recorded once for good");
}

// SS-VT-09: once bound to the protocol, the stable pool's hook never changes the protocol it is bound to.
rule vtSsCoreIsWrittenOnlyWhileUnbound(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_SS(f) } {
    setupssAMMHook(e);

    address coreBefore = ghostSsCore;

    f(e, args);

    assert(coreBefore != 0 => ghostSsCore == coreBefore, "a bound hook keeps its core for good");
}

// SS-VT-10: once bound to the protocol, the stable pool's hook never changes the currency id it was bound to.
rule vtSsCurrencyIdIsWrittenOnlyWhileUnbound(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_SS(f) } {
    setupssAMMHook(e);

    bool bound = ghostSsCore != 0;
    bytes32 idBefore = ghostSsCurrencyId;

    f(e, args);

    assert(bound => ghostSsCurrencyId == idBefore, "a bound hook serves one currency id for good");
}

// --- unit_tests ---

// SS-UT-09: the stable pool's hook answers a pool opening it admits with the reply the PoolManager accepts.
rule utSsAdmittedInitializationGetsTheAnswerThePoolManagerAccepts(env e, address sender,
    PoolIdLibrary.PoolKey key, uint160 sqrtPriceX96)
{
    setupssAMMHook(e);

    bytes4 answer = _ssAMMHook.beforeInitialize(e, sender, key, sqrtPriceX96);

    assert(answer == to_bytes4(sig:beforeInitialize(address, PoolIdLibrary.PoolKey, uint160).selector),
        "an opening the hook admits gets the answer the PoolManager expects");
}

// SS-UT-16: binding the stable pool's hook records exactly the currency id the binding names.
rule utSsBindRecordsTheCurrencyIdItNames(env e, address core, bytes32 id) {
    setupssAMMHook(e);

    _ssAMMHook.bindCurrency(e, core, id);

    assert(ghostSsCurrencyId == id, "a bind keeps the currency id it was given");
}

// SS-UT-17: the stable pool's scale view reports the frozen scale of its first currency, then of its second.
rule utSsWadScalesReportsTheFrozenScalesInOrder(env e) {
    setupssAMMHook(e);

    uint256 scaleZero;
    uint256 scaleOne;
    scaleZero, scaleOne = _ssAMMHook.wadScales(e);

    assert(scaleZero == ghostSsWadScaleZero64 && scaleOne == ghostSsWadScaleOne64,
        "the hook reports its two scales in currency order");
}

// SS-UT-18: until the stable pool's hook is bound, a valueless read of its claimable rent returns zero.
rule utSsUnboundHookShowsNoClaimableRent(env e, address holder) {
    setupssAMMHook(e);
    require(ghostSsCore == 0, "SCOPE: a hook not yet bound to a core");
    require(e.msg.value == 0, "SCOPE: a valueless call to a non-payable view");

    uint256 shown = _ssAMMHook.claimableRent@withrevert(e, holder);
    bool reverted = lastReverted;

    assert(!reverted && shown == 0, "an unbound hook answers that no one has rent to claim");
}

// --- reachability ---

// SS-RC-10: the PoolManager can open the stable pool on two tokens, the hook recording the key and opener.
rule rcSsThePoolManagerCanOpenThePool(env e, address sender, PoolIdLibrary.PoolKey key, uint160 sqrtPriceX96) {
    setupssAMMHook(e);
    requireSsPoolManagerOpensAPool(sender, key.currency0, key.currency1, key.hooks);
    address poolManager = _ssAMMHook.poolManager();
    require(SS_IS_A_TOKEN_LEG(key.currency0, poolManager) && SS_IS_A_TOKEN_LEG(key.currency1, poolManager)
        && key.currency0 != _HelperCVL && key.currency1 != _HelperCVL,
        "SCOPE: a key of two token legs, the pool the factory opens");

    bytes4 answer = _ssAMMHook.beforeInitialize(e, sender, key, sqrtPriceX96);

    satisfy(answer == to_bytes4(sig:beforeInitialize(address, PoolIdLibrary.PoolKey, uint160).selector)
        && SS_POOL_KEY_IS(key.currency0, key.currency1, key.fee, key.tickSpacing, key.hooks)
        && ghostSsInitializer == sender,
        "the PoolManager can open the hook's one pool for its opener");
}

// --- reverts ---

// SS-RV-24: binding the stable pool's hook with no value fails exactly when bound or not called by its opener.
rule rvSsBindCurrencyRefusesIffAlreadyBoundOrNotTheInitializer(env e, address core, bytes32 id) {
    setupssAMMHook(e);
    require(e.msg.value == 0, "SCOPE: the zero value call; bindCurrency is not payable");

    bool alreadyBound = ghostSsCore != 0;
    bool callerNotInitializer = e.msg.sender != ghostSsInitializer;

    _ssAMMHook.bindCurrency@withrevert(e, core, id);
    bool reverted = lastReverted;

    assert(reverted <=> (alreadyBound || callerNotInitializer),
        "only the pool's opener binds, and only an unbound hook");
}

// SS-RV-29: the stable pool's hook admits the PoolManager's valueless first opening on tokens up to 18 decimals.
rule rvSsBeforeInitializeAdmitsTheFirstOpeningFromThePoolManager(env e, address sender,
    PoolIdLibrary.PoolKey key, uint160 sqrtPriceX96)
{
    setupssAMMHook(e);
    require(e.msg.value == 0, "SCOPE: the zero value call; callbacks are not payable");
    address poolManager = _ssAMMHook.poolManager();
    require(SS_IS_A_TOKEN_LEG(key.currency0, poolManager) && SS_IS_A_TOKEN_LEG(key.currency1, poolManager),
        "UNSAFE: two token legs; a non token leg refuses in decimals()");
    require(key.currency0 != _HelperCVL && key.currency1 != _HelperCVL,
        "SAFE: the decoding helper is never a pool currency");

    bool callerNotPoolManager = e.msg.sender != poolManager;
    bool alreadyOpen = ghostSsPoolKeyHooks != 0;
    require(!callerNotPoolManager, "SCOPE: the PoolManager forwards the opening");
    require(!alreadyOpen, "SCOPE: no pool is open yet");

    _ssAMMHook.beforeInitialize@withrevert(e, sender, key, sqrtPriceX96);
    bool reverted = lastReverted;

    assert(!reverted, "the PoolManager's first opening on two token legs goes through");
}

// SS-RV-30: the stable pool's hook refuses a pool opening once a pool is open, whoever asks.
rule rvSsBeforeInitializeRefusesOnceAPoolIsOpen(env e, address sender, PoolIdLibrary.PoolKey key,
    uint160 sqrtPriceX96)
{
    setupssAMMHook(e);

    bool alreadyOpen = ghostSsPoolKeyHooks != 0;

    _ssAMMHook.beforeInitialize@withrevert(e, sender, key, sqrtPriceX96);
    bool reverted = lastReverted;

    assert(alreadyOpen => reverted, "a hook with an open pool never opens a second one");
}

// --- access_control ---

// SS-AC-04: only the stable pool's opener moves the protocol binding of its hook.
rule acSsOnlyThePoolsOpenerBindsTheCore(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_SS(f) } {
    setupssAMMHook(e);

    address initializer = ghostSsInitializer;
    address coreBefore = ghostSsCore;

    f(e, args);

    assert(ghostSsCore != coreBefore => e.msg.sender == initializer, "no one but the pool's opener binds its core");
}

// SS-AC-05: only the PoolManager moves the pool key the stable pool's hook records.
rule acSsOnlyThePoolManagerOpensThePool(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_SS(f) } {
    setupssAMMHook(e);

    address poolManager = _ssAMMHook.poolManager();
    address currencyZeroBefore = ghostSsPoolKeyCurrencyZero;
    address currencyOneBefore = ghostSsPoolKeyCurrencyOne;
    mathint feeBefore = ghostSsPoolKeyFee24;
    mathint tickSpacingBefore = ghostSsPoolKeyTickSpacing24;
    address hooksBefore = ghostSsPoolKeyHooks;

    f(e, args);

    bool keyMoved = !SS_POOL_KEY_IS(currencyZeroBefore, currencyOneBefore, feeBefore, tickSpacingBefore,
        hooksBefore);
    assert(keyMoved => e.msg.sender == poolManager, "only the PoolManager sets the pool the hook serves");
}

// --- reverts, continued ---

// SS-RV-34: the stable pool's hook refuses a pool opening on a token of more than 18 decimals.
// NOTE: The token setup is left out, as its 18-decimal cap hides this refusal.
rule rvSsBeforeInitializeRefusesALegAboveEighteenDecimals(env e, address sender, PoolIdLibrary.PoolKey key,
    uint160 sqrtPriceX96)
{
    setupEnv(e);
    address poolManager = _ssAMMHook.poolManager();
    require(SS_IS_A_TOKEN_LEG(key.currency0, poolManager) && SS_IS_A_TOKEN_LEG(key.currency1, poolManager),
        "SCOPE: two token legs, whose decimals the token model answers; a leg with no decimals() refuses anyway");
    require(key.currency0 != _HelperCVL && key.currency1 != _HelperCVL,
        "SAFE: the decoding helper is never a pool currency");

    bool wideLeg = ghostERC20Decimals8[key.currency0] > 18 || ghostERC20Decimals8[key.currency1] > 18;

    _ssAMMHook.beforeInitialize@withrevert(e, sender, key, sqrtPriceX96);
    bool reverted = lastReverted;

    assert(wideLeg => reverted, "a pool never opens on a leg of more than 18 decimals");
}
