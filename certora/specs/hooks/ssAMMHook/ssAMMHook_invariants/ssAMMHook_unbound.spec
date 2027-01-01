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

// --- valid_state ---

// SS-VS-17: an unbound stable pool holds no shares, pending shares, rent debt or pending rent.
invariant unboundHookHoldsNoSharesNoPendingSharesNoRentDebtAndNoPendingRent(env e)
    SS_BOUND_CORE() == 0 => (ghostSsTotalShares256 == 0 && ghostSsTotalPending256 == 0
        && (forall address o. ghostSsShares256[o] == 0 && ghostSsPendingShares256[o] == 0
            && ghostSsRentDebtOf256[o] == 0 && ghostSsRentPendingOf256[o] == 0))
filtered { f -> !EXCLUDED_FUNCTION_SS(f) } { preserved with (env eFunc) { SETUP_SS(e, eFunc); } }

// --- variable_transitions ---

// SS-VT-06: once the stable pool is open, its first currency's frozen scale never moves.
rule vtSsFirstScaleIsWrittenOnlyWhileThePoolIsUnset(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_SS(f) } {
    setupssAMMHook(e);

    bool opened = ghostSsPoolKeyHooks != 0;
    mathint scaleBefore = ghostSsWadScaleZero64;

    f(e, args);

    assert(opened => ghostSsWadScaleZero64 == scaleBefore, "currency0's decimal scale never changes after opening");
}

// SS-VT-07: once the stable pool is open, its second currency's frozen scale never moves.
rule vtSsSecondScaleIsWrittenOnlyWhileThePoolIsUnset(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_SS(f) } {
    setupssAMMHook(e);

    bool opened = ghostSsPoolKeyHooks != 0;
    mathint scaleBefore = ghostSsWadScaleOne64;

    f(e, args);

    assert(opened => ghostSsWadScaleOne64 == scaleBefore, "currency1's decimal scale never changes after opening");
}

// SS-VT-08 is retired: the hook records no pool opener since it sits behind a beacon proxy.

// SS-VT-09: once bound, the stable pool never changes the protocol it is bound to. The core is an immutable of the
// logic, so what this can still catch is a call that unbinds the hook.
rule vtSsCoreIsWrittenOnlyWhileUnbound(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_SS(f) } {
    setupssAMMHook(e);

    address coreBefore = SS_BOUND_CORE();

    f(e, args);

    assert(coreBefore != 0 => SS_BOUND_CORE() == coreBefore, "a bound hook keeps its core for good");
}

// SS-VT-10: once bound, the stable pool never changes the currency id it was bound to.
rule vtSsCurrencyIdIsWrittenOnlyWhileUnbound(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_SS(f) } {
    setupssAMMHook(e);

    bool bound = SS_BOUND_CORE() != 0;
    bytes32 idBefore = ghostSsCurrencyId;

    f(e, args);

    assert(bound => ghostSsCurrencyId == idBefore, "a bound hook serves one currency id for good");
}

// --- high_level ---

// SS-HL-58: the stable pool answers an admitted opening with the reply the PoolManager accepts.
rule hlSsAdmittedInitializationGetsTheAnswerThePoolManagerAccepts(env e, address sender,
    PoolIdLibrary.PoolKey key, uint160 sqrtPriceX96)
{
    setupssAMMHook(e);

    bytes4 answer = _ssAMMHook.beforeInitialize(e, sender, key, sqrtPriceX96);

    assert(answer == to_bytes4(sig:beforeInitialize(address, PoolIdLibrary.PoolKey, uint160).selector),
        "an opening the hook admits gets the answer the PoolManager expects");
}

// SS-HL-65: binding the stable pool's hook records exactly the currency id the binding names.
rule hlSsBindRecordsTheCurrencyIdItNames(env e, bytes32 id) {
    setupssAMMHook(e);

    _ssAMMHook.bindCurrency(e, id);

    assert(ghostSsCurrencyId == id, "a bind keeps the currency id it was given");
}

// SS-HL-66: the scale view reports the first currency's frozen scale, then the second's.
rule hlSsWadScalesReportsTheFrozenScalesInOrder(env e) {
    setupssAMMHook(e);

    uint256 scaleZero;
    uint256 scaleOne;
    scaleZero, scaleOne = _ssAMMHook.wadScales(e);

    assert(scaleZero == ghostSsWadScaleZero64 && scaleOne == ghostSsWadScaleOne64,
        "the hook reports its two scales in currency order");
}

// SS-HL-67: until the stable pool is bound, a valueless read of claimable rent returns zero.
rule hlSsUnboundHookShowsNoClaimableRent(env e, address holder) {
    setupssAMMHook(e);
    require(SS_BOUND_CORE() == 0, "SCOPE: a hook not yet bound to a core");
    require ssNoEtherSent(e);

    uint256 shown = _ssAMMHook.claimableRent@withrevert(e, holder);
    bool reverted = lastReverted;

    assert(!reverted && shown == 0, "an unbound hook answers that no one has rent to claim");
}

// --- reachability ---

// SS-RC-10: the PoolManager can open the stable pool on two tokens, recording its key.
rule rcSsThePoolManagerCanOpenThePool(env e, address sender, PoolIdLibrary.PoolKey key, uint160 sqrtPriceX96) {
    setupssAMMHook(e);
    requireSsPoolManagerOpensAPool(sender, key.currency0, key.currency1, key.hooks);
    address poolManager = _ssAMMHook.poolManager();
    require(SS_IS_A_TOKEN_LEG(key.currency0, poolManager) && SS_IS_A_TOKEN_LEG(key.currency1, poolManager)
        && key.currency0 != _HelperCVL && key.currency1 != _HelperCVL,
        "SCOPE: a key of two token legs, the pool the factory opens");

    bytes4 answer = _ssAMMHook.beforeInitialize(e, sender, key, sqrtPriceX96);

    satisfy(answer == to_bytes4(sig:beforeInitialize(address, PoolIdLibrary.PoolKey, uint160).selector)
        && SS_POOL_KEY_IS(key.currency0, key.currency1, key.fee, key.tickSpacing, key.hooks),
        "the PoolManager can open the hook's one pool");
}

// --- reverts ---

// SS-RV-24: a valueless bind fails exactly if the hook is already bound or the caller is not the core's factory.
// The rule keeps the name of its row; the admitted caller was the pool's recorded initializer before the proxy port.
rule rvSsBindCurrencyRefusesIffAlreadyBoundOrNotTheInitializer(env e, bytes32 id) {
    setupssAMMHook(e);
    require(ssNoEtherSent(e), "SCOPE: the zero value call; bindCurrency is not payable, as SS-RV-24a asserts");

    bool alreadyBound = ghostSsCurrencyId != to_bytes32(0);
    bool callerNotFactory = e.msg.sender != ghostMvCvlFactory;

    _ssAMMHook.bindCurrency@withrevert(e, id);
    bool reverted = lastReverted;

    assert(reverted <=> (alreadyBound || callerNotFactory),
        "only the core's factory binds, and only an unbound hook");
}

// SS-RV-29: the stable pool admits the factory's valueless first opening on tokens up to 18 decimals.
rule rvSsBeforeInitializeAdmitsTheFirstOpeningFromThePoolManager(env e, address sender,
    PoolIdLibrary.PoolKey key, uint160 sqrtPriceX96)
{
    setupssAMMHook(e);
    require ssNoEtherSent(e);
    address poolManager = _ssAMMHook.poolManager();
    require(SS_IS_A_TOKEN_LEG(key.currency0, poolManager) && SS_IS_A_TOKEN_LEG(key.currency1, poolManager),
        "UNSAFE: two token legs; a non token leg refuses in decimals()");
    require(key.currency0 != _HelperCVL && key.currency1 != _HelperCVL,
        "SAFE: the decoding helper is never a pool currency");

    bool callerNotPoolManager = e.msg.sender != poolManager;
    bool alreadyOpen = ghostSsPoolKeyHooks != 0;
    require(!callerNotPoolManager, "SCOPE: the PoolManager forwards the opening");
    require(!alreadyOpen, "SCOPE: no pool is open yet");
    require(sender == ghostMvCvlFactory, "SCOPE: the factory bound to the hook's core opens the pool");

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

// SS-AC-04: only the core's factory moves the protocol binding of the stable pool's hook.
rule acSsOnlyThePoolsOpenerBindsTheCore(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_SS(f) } {
    setupssAMMHook(e);

    address coreBefore = SS_BOUND_CORE();

    f(e, args);

    assert(SS_BOUND_CORE() != coreBefore => e.msg.sender == ghostMvCvlFactory,
        "no one but the core's factory binds the hook");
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

// SS-RV-34: the stable pool refuses an opening on a token of more than 18 decimals.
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

// --- variable_transitions, continued ---

// SS-VT-15: no call on a deployed stable pool's hook moves its amplification or its commitment lock.
// NOTE: Both were immutables before the hook sat behind a proxy. They share a slot with the two decimal scales that
// beforeInitialize writes. The storage is read directly, not through the mirrors. initialize is out of the scene
// (ssAMMHook_base.spec): that the proxy's latch refuses a second call is not shown here.
rule vtSsAmplificationAndCommitmentLockNeverMove(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_SS(f) } {
    setupssAMMHook(e);

    uint64 amplificationBefore = _ssAMMHook.amplification;
    uint64 lockBefore = _ssAMMHook.commitmentLock;

    f(e, args);

    assert(_ssAMMHook.amplification == amplificationBefore, "the pool's amplification never changes");
    assert(_ssAMMHook.commitmentLock == lockBefore, "the pool's commitment lock never changes");
}
