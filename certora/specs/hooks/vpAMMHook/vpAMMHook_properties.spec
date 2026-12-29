// vpAMM hook: flags, answers, no deltas or fee, what it admits only from the core, refusals and callers. Own file: its own definitions.

import "setup/vpAMMHook_base.spec";
import "setup/vpAMMHook_solo.spec";
import "setup/vpAMMHook_properties_definitions.spec";

// The scene's neighbour models, bound at every setup.
override function setupvpAMMHookModels() {
    setupvpAMMHookNeighbours();
}

// --- high_level ---

// VP-HL-01: the vpAMM hook asks the PoolManager to call it before every pool initialization.
rule hlVpHookAsksToBeCalledBeforeEveryInitialization(env e) {
    setupvpAMMHook(e);

    Hooks.Permissions permissions = _vpAMMHook.getHookPermissions(e);

    assert(permissions.beforeInitialize, "the hook asks to be called before a pool opens");
}

// VP-HL-02: the vpAMM hook asks the PoolManager to call it before every liquidity addition.
rule hlVpHookAsksToBeCalledBeforeEveryLiquidityAddition(env e) {
    setupvpAMMHook(e);

    Hooks.Permissions permissions = _vpAMMHook.getHookPermissions(e);

    assert(permissions.beforeAddLiquidity, "the hook asks to be called before a liquidity addition");
}

// VP-HL-03: the vpAMM hook asks the PoolManager to call it before every swap.
rule hlVpHookAsksToBeCalledBeforeEverySwap(env e) {
    setupvpAMMHook(e);

    Hooks.Permissions permissions = _vpAMMHook.getHookPermissions(e);

    assert(permissions.beforeSwap, "the hook asks to be called before a swap");
}

// VP-HL-04: the vpAMM hook asks the PoolManager to call it before every donation.
rule hlVpHookAsksToBeCalledBeforeEveryDonation(env e) {
    setupvpAMMHook(e);

    Hooks.Permissions permissions = _vpAMMHook.getHookPermissions(e);

    assert(permissions.beforeDonate, "the hook asks to be called before a donation");
}

// VP-HL-05: every callback the vpAMM hook asks for is one it implements.
rule hlVpHookAsksForNoCallbackItLeavesUnimplemented(env e) {
    setupvpAMMHook(e);

    Hooks.Permissions permissions = _vpAMMHook.getHookPermissions(e);

    assert(!permissions.afterInitialize && !permissions.afterAddLiquidity && !permissions.beforeRemoveLiquidity
        && !permissions.afterRemoveLiquidity && !permissions.afterSwap && !permissions.afterDonate,
        "the hook asks for no callback it leaves unimplemented");
}

// VP-HL-06: the vpAMM hook claims no returned delta, on a swap or a liquidity change.
rule hlVpHookAsksForNoReturnedDelta(env e) {
    setupvpAMMHook(e);

    Hooks.Permissions permissions = _vpAMMHook.getHookPermissions(e);

    assert(!permissions.beforeSwapReturnDelta && !permissions.afterSwapReturnDelta
        && !permissions.afterAddLiquidityReturnDelta && !permissions.afterRemoveLiquidityReturnDelta,
        "the hook asks the PoolManager to honour no returned delta");
}

// VP-HL-07: a swap the vpAMM hook admits carries no hook delta on either token.
rule hlVpAdmittedSwapCarriesNoDelta(env e, address sender, PoolIdLibrary.PoolKey key, Hooks.SwapParams params,
    bytes hookData)
{
    setupvpAMMHook(e);

    bytes4 answer;
    BeforeSwapDeltaLibrary.BeforeSwapDelta delta;
    uint24 feeOverride;
    answer, delta, feeOverride = _vpAMMHook.beforeSwap(e, sender, key, params, hookData);

    assert(to_mathint(delta) == 0, "an admitted swap gets no hook delta on either leg");
}

// VP-HL-08: for a swap it admits, the vpAMM hook asks for no fee override.
rule hlVpAdmittedSwapOverridesNoFee(env e, address sender, PoolIdLibrary.PoolKey key, Hooks.SwapParams params,
    bytes hookData)
{
    setupvpAMMHook(e);

    bytes4 answer;
    BeforeSwapDeltaLibrary.BeforeSwapDelta delta;
    uint24 feeOverride;
    answer, delta, feeOverride = _vpAMMHook.beforeSwap(e, sender, key, params, hookData);

    assert(feeOverride == 0, "an admitted swap keeps the pool's own fee");
}

// VP-HL-09: a pool initialization the vpAMM hook admits gets the answer the PoolManager accepts.
rule hlVpAdmittedInitializationGetsTheAnswerThePoolManagerAccepts(env e, address sender,
    PoolIdLibrary.PoolKey key, uint160 sqrtPriceX96)
{
    setupvpAMMHook(e);

    bytes4 answer = _vpAMMHook.beforeInitialize(e, sender, key, sqrtPriceX96);

    assert(answer == to_bytes4(sig:beforeInitialize(address, PoolIdLibrary.PoolKey, uint160).selector),
        "an admitted pool opening is answered as the PoolManager expects");
}

// VP-HL-10: a liquidity addition the vpAMM hook admits gets the answer the PoolManager accepts.
rule hlVpAdmittedLiquidityAdditionGetsTheAnswerThePoolManagerAccepts(env e, address sender,
    PoolIdLibrary.PoolKey key, Hooks.ModifyLiquidityParams params, bytes hookData)
{
    setupvpAMMHook(e);

    bytes4 answer = _vpAMMHook.beforeAddLiquidity(e, sender, key, params, hookData);

    assert(answer == to_bytes4(sig:beforeAddLiquidity(address, PoolIdLibrary.PoolKey,
        Hooks.ModifyLiquidityParams, bytes).selector),
        "an admitted liquidity addition is answered as the PoolManager expects");
}

// VP-HL-11: a swap the vpAMM hook admits gets the answer the PoolManager accepts.
rule hlVpAdmittedSwapGetsTheAnswerThePoolManagerAccepts(env e, address sender, PoolIdLibrary.PoolKey key,
    Hooks.SwapParams params, bytes hookData)
{
    setupvpAMMHook(e);

    bytes4 answer;
    BeforeSwapDeltaLibrary.BeforeSwapDelta delta;
    uint24 feeOverride;
    answer, delta, feeOverride = _vpAMMHook.beforeSwap(e, sender, key, params, hookData);

    assert(answer == to_bytes4(sig:beforeSwap(address, PoolIdLibrary.PoolKey, Hooks.SwapParams, bytes).selector),
        "an admitted swap is answered as the PoolManager expects");
}

// --- reachability ---

// VP-RC-01: the vpAMM hook can admit the factory's pool opening with the answer the PoolManager accepts.
rule rcVpThePoolManagerCanOpenAPoolForTheFactory(env e, PoolIdLibrary.PoolKey key, uint160 sqrtPriceX96) {
    setupvpAMMHook(e);

    address poolManager = _vpAMMHook.poolManager(e);
    address core = _vpAMMHook.metaVifi(e);
    vpRequireDistinctDeployment(poolManager, core);
    require(e.msg.sender == poolManager, "SCOPE: the PoolManager forwards the initialization");

    bytes4 answer = _vpAMMHook.beforeInitialize(e, ghostMvCvlFactory, key, sqrtPriceX96);

    satisfy(answer == to_bytes4(sig:beforeInitialize(address, PoolIdLibrary.PoolKey, uint160).selector),
        "the factory's initialization passes the hook with the answer expected");
}

// VP-RC-02: the vpAMM hook can admit the protocol's liquidity with the answer the PoolManager accepts.
rule rcVpThePoolManagerCanAddTheCoresLiquidity(env e, PoolIdLibrary.PoolKey key,
    Hooks.ModifyLiquidityParams params, bytes hookData)
{
    setupvpAMMHook(e);

    address poolManager = _vpAMMHook.poolManager(e);
    address core = _vpAMMHook.metaVifi(e);
    vpRequireDistinctDeployment(poolManager, core);
    require(e.msg.sender == poolManager, "SCOPE: the PoolManager forwards the liquidity addition");

    bytes4 answer = _vpAMMHook.beforeAddLiquidity(e, core, key, params, hookData);

    satisfy(answer == to_bytes4(sig:beforeAddLiquidity(address, PoolIdLibrary.PoolKey,
        Hooks.ModifyLiquidityParams, bytes).selector),
        "the core's liquidity addition passes the hook with the answer expected");
}

// VP-RC-03: the vpAMM hook can admit the protocol's swap with the answer the PoolManager accepts.
rule rcVpThePoolManagerCanCarryTheCoresSwap(env e, PoolIdLibrary.PoolKey key, Hooks.SwapParams params,
    bytes hookData)
{
    setupvpAMMHook(e);

    address poolManager = _vpAMMHook.poolManager(e);
    address core = _vpAMMHook.metaVifi(e);
    vpRequireDistinctDeployment(poolManager, core);
    require(e.msg.sender == poolManager, "SCOPE: the PoolManager forwards the swap");

    bytes4 answer;
    BeforeSwapDeltaLibrary.BeforeSwapDelta delta;
    uint24 feeOverride;
    answer, delta, feeOverride = _vpAMMHook.beforeSwap(e, core, key, params, hookData);

    satisfy(answer == to_bytes4(sig:beforeSwap(address, PoolIdLibrary.PoolKey, Hooks.SwapParams, bytes).selector),
        "the core's swap passes the hook with the answer expected");
}

// --- reverts ---

// VP-RV-01: the vpAMM hook admits a pool exactly when the factory opens it through the PoolManager.
rule rvVpBeforeInitializeRefusesIffNotTheFactoryThroughThePoolManager(env e, address sender,
    PoolIdLibrary.PoolKey key, uint160 sqrtPriceX96)
{
    setupvpAMMHook(e);

    address poolManager = _vpAMMHook.poolManager(e);
    bool callerNotPoolManager = e.msg.sender != poolManager;
    bool initializerNotFactory = sender != ghostMvCvlFactory;

    _vpAMMHook.beforeInitialize@withrevert(e, sender, key, sqrtPriceX96);
    bool reverted = lastReverted;

    assert(reverted <=> (callerNotPoolManager || initializerNotFactory),
        "a pool opens exactly for the core's factory through the PoolManager");
}

// VP-RV-02: the vpAMM hook admits added liquidity exactly when the protocol sends it via the PoolManager.
rule rvVpBeforeAddLiquidityRefusesIffNotTheCoreThroughThePoolManager(env e, address sender,
    PoolIdLibrary.PoolKey key, Hooks.ModifyLiquidityParams params, bytes hookData)
{
    setupvpAMMHook(e);

    address poolManager = _vpAMMHook.poolManager(e);
    address core = _vpAMMHook.metaVifi(e);
    bool callerNotPoolManager = e.msg.sender != poolManager;
    bool senderNotCore = sender != core;

    _vpAMMHook.beforeAddLiquidity@withrevert(e, sender, key, params, hookData);
    bool reverted = lastReverted;

    assert(reverted <=> (callerNotPoolManager || senderNotCore),
        "liquidity is added exactly for the core through the PoolManager");
}

// VP-RV-03: the vpAMM hook admits exactly the protocol's swaps through the PoolManager with no protocol fee.
rule rvVpBeforeSwapRefusesIffNotTheCoreThroughThePoolManager(env e, address sender, PoolIdLibrary.PoolKey key,
    Hooks.SwapParams params, bytes hookData)
{
    setupvpAMMHook(e);

    address poolManager = _vpAMMHook.poolManager(e);
    address core = _vpAMMHook.metaVifi(e);
    bool callerNotPoolManager = e.msg.sender != poolManager;
    bool senderNotCore = sender != core;
    bool protocolFeeSet = _vpAMMHook.protocolFeeExt(e, key) != 0;

    _vpAMMHook.beforeSwap@withrevert(e, sender, key, params, hookData);
    bool reverted = lastReverted;

    assert(reverted <=> (callerNotPoolManager || senderNotCore || protocolFeeSet),
        "a swap passes exactly for the core through the PoolManager while the pool charges no protocol fee");
}

// VP-RV-04: the vpAMM hook refuses every donation, whoever donates, the protocol included.
rule rvVpBeforeDonateRefusesEveryDonation(env e, address sender, PoolIdLibrary.PoolKey key, uint256 amount0,
    uint256 amount1, bytes hookData)
{
    setupvpAMMHook(e);

    _vpAMMHook.beforeDonate@withrevert(e, sender, key, amount0, amount1, hookData);
    bool reverted = lastReverted;

    assert(reverted, "no one can donate to a vpAMM pool, the core included");
}

// VP-RV-05: the vpAMM hook refuses every after-initialization call, a callback it does not implement.
rule rvVpAfterInitializeRefusesEveryCall(env e, address sender, PoolIdLibrary.PoolKey key, uint160 sqrtPriceX96,
    int24 tick)
{
    setupvpAMMHook(e);

    _vpAMMHook.afterInitialize@withrevert(e, sender, key, sqrtPriceX96, tick);
    bool reverted = lastReverted;

    assert(reverted, "the hook implements no callback after a pool opens");
}

// VP-RV-06: the vpAMM hook refuses every before-removal call, a callback it does not implement.
rule rvVpBeforeRemoveLiquidityRefusesEveryCall(env e, address sender, PoolIdLibrary.PoolKey key,
    Hooks.ModifyLiquidityParams params, bytes hookData)
{
    setupvpAMMHook(e);

    _vpAMMHook.beforeRemoveLiquidity@withrevert(e, sender, key, params, hookData);
    bool reverted = lastReverted;

    assert(reverted, "the hook implements no callback before a removal");
}

// VP-RV-07: the vpAMM hook refuses every after-addition call, a callback it does not implement.
rule rvVpAfterAddLiquidityRefusesEveryCall(env e, address sender, PoolIdLibrary.PoolKey key,
    Hooks.ModifyLiquidityParams params, BalanceDeltaLibrary.BalanceDelta delta,
    BalanceDeltaLibrary.BalanceDelta feesAccrued, bytes hookData)
{
    setupvpAMMHook(e);

    _vpAMMHook.afterAddLiquidity@withrevert(e, sender, key, params, delta, feesAccrued, hookData);
    bool reverted = lastReverted;

    assert(reverted, "the hook implements no callback after an addition");
}

// VP-RV-08: the vpAMM hook refuses every after-removal call, a callback it does not implement.
rule rvVpAfterRemoveLiquidityRefusesEveryCall(env e, address sender, PoolIdLibrary.PoolKey key,
    Hooks.ModifyLiquidityParams params, BalanceDeltaLibrary.BalanceDelta delta,
    BalanceDeltaLibrary.BalanceDelta feesAccrued, bytes hookData)
{
    setupvpAMMHook(e);

    _vpAMMHook.afterRemoveLiquidity@withrevert(e, sender, key, params, delta, feesAccrued, hookData);
    bool reverted = lastReverted;

    assert(reverted, "the hook implements no callback after a removal");
}

// VP-RV-09: the vpAMM hook refuses every after-swap call, a callback it does not implement.
rule rvVpAfterSwapRefusesEveryCall(env e, address sender, PoolIdLibrary.PoolKey key, Hooks.SwapParams params,
    BalanceDeltaLibrary.BalanceDelta delta, bytes hookData)
{
    setupvpAMMHook(e);

    _vpAMMHook.afterSwap@withrevert(e, sender, key, params, delta, hookData);
    bool reverted = lastReverted;

    assert(reverted, "the hook implements no callback after a swap");
}

// VP-RV-10: the vpAMM hook refuses every after-donation call, a callback it does not implement.
rule rvVpAfterDonateRefusesEveryCall(env e, address sender, PoolIdLibrary.PoolKey key, uint256 amount0,
    uint256 amount1, bytes hookData)
{
    setupvpAMMHook(e);

    _vpAMMHook.afterDonate@withrevert(e, sender, key, amount0, amount1, hookData);
    bool reverted = lastReverted;

    assert(reverted, "the hook implements no callback after a donation");
}

// --- access_control ---

// VP-AC-01: no caller but the PoolManager gets through any callback of the vpAMM hook.
rule acVpOnlyThePoolManagerGetsThroughACallback(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_VP(f) } {
    setupvpAMMHook(e);

    address poolManager = _vpAMMHook.poolManager(e);
    bool callerNotPoolManager = e.msg.sender != poolManager;

    f@withrevert(e, args);
    bool reverted = lastReverted;

    assert(callerNotPoolManager => reverted, "a caller other than the PoolManager cannot run a hook callback");
}
