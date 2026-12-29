// VARQ hook: swap deltas and balances, flags, fee, pay-in, the swaps it can carry, its refusals and callers. Own file: its own definitions.

import "VARQHook_valid_state.spec";
import "setup/VARQHook_solo.spec";
import "setup/VARQHook_properties_definitions.spec";

// The scene's neighbour models, bound at every setup.
override function setupVARQHookModels() {
    setupVARQHookNeighbours();
}

// --- high_level ---

// VA-HL-01: a VARQ swap's returned delta nets the hook's open PoolManager balance on the first currency.
rule hlVaSwapClosesTheHooksOpenBalanceOnCurrencyZero(env e, address sender, PoolIdLibrary.PoolKey key,
    Hooks.SwapParams params, bytes hookData)
{
    setupVARQHookValidState(e);
    vaRequireSwapOnTheBoundPool(key);

    address poolManager = _VARQHook.poolManager();
    bool specifiedOnZero = VA_SPECIFIED_ON_CURRENCY_ZERO(params.zeroForOne, params.amountSpecified < 0);
    mathint openBefore = ghostPoolManagerCurrencyDelta[poolManager][_VARQHook][key.currency0];

    bytes4 answer;
    BeforeSwapDeltaLibrary.BeforeSwapDelta delta;
    uint24 feeOverride;
    answer, delta, feeOverride = _VARQHook.beforeSwap(e, sender, key, params, hookData);
    int128 specified = _HelperCVL.getSpecifiedDelta(delta);
    int128 unspecified = _HelperCVL.getUnspecifiedDelta(delta);

    mathint legZero = specifiedOnZero ? specified : unspecified;
    assert(ghostPoolManagerCurrencyDelta[poolManager][_VARQHook][key.currency0] + legZero == openBefore,
        "the returned delta nets the hook's balance on currency0 to zero");
}

// VA-HL-02: a VARQ swap's returned delta nets the hook's open PoolManager balance on the second currency.
rule hlVaSwapClosesTheHooksOpenBalanceOnCurrencyOne(env e, address sender, PoolIdLibrary.PoolKey key,
    Hooks.SwapParams params, bytes hookData)
{
    setupVARQHookValidState(e);
    vaRequireSwapOnTheBoundPool(key);

    address poolManager = _VARQHook.poolManager();
    bool specifiedOnZero = VA_SPECIFIED_ON_CURRENCY_ZERO(params.zeroForOne, params.amountSpecified < 0);
    mathint openBefore = ghostPoolManagerCurrencyDelta[poolManager][_VARQHook][key.currency1];

    bytes4 answer;
    BeforeSwapDeltaLibrary.BeforeSwapDelta delta;
    uint24 feeOverride;
    answer, delta, feeOverride = _VARQHook.beforeSwap(e, sender, key, params, hookData);
    int128 specified = _HelperCVL.getSpecifiedDelta(delta);
    int128 unspecified = _HelperCVL.getUnspecifiedDelta(delta);

    mathint legOne = specifiedOnZero ? unspecified : specified;
    assert(ghostPoolManagerCurrencyDelta[poolManager][_VARQHook][key.currency1] + legOne == openBefore,
        "the returned delta nets the hook's balance on currency1 to zero");
}

// VA-HL-03: a swap on the VARQ pool leaves the hook's USDC balance unchanged.
rule hlVaSwapLeavesTheHooksUsdcUnchanged(env e, address sender, PoolIdLibrary.PoolKey key, Hooks.SwapParams params,
    bytes hookData)
{
    setupVARQHookValidState(e);
    vaRequireSwapOnTheBoundPool(key);

    address usdc = _VARQHook.usdc();
    mathint heldBefore = ghostERC20Balances128[usdc][_VARQHook];

    _VARQHook.beforeSwap(e, sender, key, params, hookData);

    assert(ghostERC20Balances128[usdc][_VARQHook] == heldBefore, "the hook keeps none of a swap's USDC");
}

// VA-HL-04: a swap on the VARQ pool leaves the hook's FT balance unchanged.
rule hlVaSwapLeavesTheHooksFtUnchanged(env e, address sender, PoolIdLibrary.PoolKey key, Hooks.SwapParams params,
    bytes hookData)
{
    setupVARQHookValidState(e);
    vaRequireSwapOnTheBoundPool(key);

    address ft = _VARQCoreStub.ft();
    mathint heldBefore = ghostERC20Balances128[ft][_VARQHook];

    _VARQHook.beforeSwap(e, sender, key, params, hookData);

    assert(ghostERC20Balances128[ft][_VARQHook] == heldBefore, "the hook keeps none of a swap's FT");
}

// VA-HL-05: the VARQ hook asks the PoolManager to call it before every pool initialization.
rule hlVaHookAsksToBeCalledBeforeEveryInitialization(env e) {
    setupVARQHookValidState(e);

    Hooks.Permissions permissions = _VARQHook.getHookPermissions(e);

    assert(permissions.beforeInitialize, "the hook asks to be called before a pool opens");
}

// VA-HL-06: the VARQ hook asks the PoolManager to call it before every liquidity addition.
rule hlVaHookAsksToBeCalledBeforeEveryLiquidityAddition(env e) {
    setupVARQHookValidState(e);

    Hooks.Permissions permissions = _VARQHook.getHookPermissions(e);

    assert(permissions.beforeAddLiquidity, "the hook asks to be called before liquidity is added");
}

// VA-HL-07: the VARQ hook asks the PoolManager to call it before every swap.
rule hlVaHookAsksToBeCalledBeforeEverySwap(env e) {
    setupVARQHookValidState(e);

    Hooks.Permissions permissions = _VARQHook.getHookPermissions(e);

    assert(permissions.beforeSwap, "the hook asks to be called before every swap");
}

// VA-HL-08: the VARQ hook asks the PoolManager to apply the delta its swap callback returns.
rule hlVaHookAsksThePoolManagerToBookItsSwapDelta(env e) {
    setupVARQHookValidState(e);

    Hooks.Permissions permissions = _VARQHook.getHookPermissions(e);

    assert(permissions.beforeSwapReturnDelta, "the hook asks for its returned swap delta to be booked");
}

// VA-HL-09: the VARQ hook asks for no callback it does not implement.
rule hlVaHookAsksForNoCallbackItDoesNotImplement(env e) {
    setupVARQHookValidState(e);

    Hooks.Permissions permissions = _VARQHook.getHookPermissions(e);

    assert(!permissions.afterInitialize && !permissions.beforeRemoveLiquidity && !permissions.afterAddLiquidity
        && !permissions.afterRemoveLiquidity && !permissions.afterSwap && !permissions.beforeDonate
        && !permissions.afterDonate,
        "the hook asks to be called at its three gates and nowhere else");
}

// VA-HL-10: the VARQ hook asks for no returned delta other than its swap delta.
rule hlVaHookAsksForNoOtherReturnedDelta(env e) {
    setupVARQHookValidState(e);

    Hooks.Permissions permissions = _VARQHook.getHookPermissions(e);

    assert(!permissions.afterSwapReturnDelta && !permissions.afterAddLiquidityReturnDelta
        && !permissions.afterRemoveLiquidityReturnDelta,
        "the hook asks for no delta after a swap or a liquidity change");
}

// VA-HL-11: a VARQ swap's delta cancels the specified amount, if the protocol trades it in full.
rule hlVaSwapCancelsTheSpecifiedAmount(env e, address sender, PoolIdLibrary.PoolKey key, Hooks.SwapParams params,
    bytes hookData)
{
    setupVARQHookValidState(e);
    vaRequireSwapOnTheBoundPool(key);

    bytes4 answer;
    BeforeSwapDeltaLibrary.BeforeSwapDelta delta;
    uint24 feeOverride;
    answer, delta, feeOverride = _VARQHook.beforeSwap(e, sender, key, params, hookData);
    int128 specified = _HelperCVL.getSpecifiedDelta(delta);

    assert(to_mathint(specified) == 0 - params.amountSpecified,
        "the hook takes over exactly the amount the swapper specified");
}

// VA-HL-12: a VARQ swap returns, as its other side, the protocol's delivered output or collected input.
rule hlVaSwapReturnsTheCoresOtherLeg(env e, address sender, PoolIdLibrary.PoolKey key, Hooks.SwapParams params,
    bytes hookData)
{
    setupVARQHookValidState(e);
    vaRequireSwapOnTheBoundPool(key);

    address poolManager = _VARQHook.poolManager();
    address input = params.zeroForOne ? key.currency0 : key.currency1;
    address output = params.zeroForOne ? key.currency1 : key.currency0;
    bool exactIn = params.amountSpecified < 0;
    mathint managerOutputBefore = ghostERC20Balances128[output][poolManager];
    mathint coreInputBefore = ghostERC20Balances128[input][_VARQCoreStub];

    bytes4 answer;
    BeforeSwapDeltaLibrary.BeforeSwapDelta delta;
    uint24 feeOverride;
    answer, delta, feeOverride = _VARQHook.beforeSwap(e, sender, key, params, hookData);
    int128 unspecified = _HelperCVL.getUnspecifiedDelta(delta);

    mathint delivered = ghostERC20Balances128[output][poolManager] - managerOutputBefore;
    mathint collected = ghostERC20Balances128[input][_VARQCoreStub] - coreInputBefore;
    assert(to_mathint(unspecified) == (exactIn ? 0 - delivered : collected),
        "the other leg of the swap is what the core delivered or collected");
}

// VA-HL-13: a VARQ swap asks the PoolManager for no fee override.
rule hlVaSwapOverridesNoFee(env e, address sender, PoolIdLibrary.PoolKey key, Hooks.SwapParams params,
    bytes hookData)
{
    setupVARQHookValidState(e);
    vaRequireSwapOnTheBoundPool(key);

    bytes4 answer;
    BeforeSwapDeltaLibrary.BeforeSwapDelta delta;
    uint24 feeOverride;
    answer, delta, feeOverride = _VARQHook.beforeSwap(e, sender, key, params, hookData);

    assert(feeOverride == 0, "a swap on the VARQ pool adds no pool fee");
}

// VA-HL-14: the VARQ hook's pay-in callback hands the protocol exactly the amount it asks for.
rule hlVaCallbackPaysTheCoreExactlyTheOwedAmount(env e, bytes32 id, address token, uint256 amountOwed,
    bytes data)
{
    setupVARQHookValidState(e);

    mathint coreBefore = ghostERC20Balances128[token][_VARQCoreStub];

    _VARQHook.varqCallback(e, id, token, amountOwed, data);

    assert(ghostERC20Balances128[token][_VARQCoreStub] == coreBefore + amountOwed,
        "the core receives exactly the amount it asked the hook for");
}

// --- reachability ---

// VA-RC-01: the PoolManager can carry a fixed USDC input through the VARQ hook into FT.
rule rcVaThePoolManagerCanCarryAnExactInputExpansion(env e, address sender, PoolIdLibrary.PoolKey key,
    Hooks.SwapParams params, bytes hookData)
{
    setupVARQHookValidState(e);
    vaRequireSwapOnTheBoundPool(key);

    address input = params.zeroForOne ? key.currency0 : key.currency1;
    require(input == _VARQHook.usdc(), "SCOPE: the swapper pays USDC in, the expansion direction");
    require(params.amountSpecified < 0, "SCOPE: the swapper fixes the input it pays");

    bytes4 answer;
    BeforeSwapDeltaLibrary.BeforeSwapDelta delta;
    uint24 feeOverride;
    answer, delta, feeOverride = _VARQHook.beforeSwap(e, sender, key, params, hookData);
    int128 unspecified = _HelperCVL.getUnspecifiedDelta(delta);

    satisfy(answer == to_bytes4(sig:beforeSwap(address, PoolIdLibrary.PoolKey, Hooks.SwapParams, bytes).selector)
        && unspecified < 0,
        "an exact input of USDC buys FT through the hook");
}

// VA-RC-02: the PoolManager can carry a fixed USDC output paid in FT through the VARQ hook.
rule rcVaThePoolManagerCanCarryAnExactOutputContraction(env e, address sender, PoolIdLibrary.PoolKey key,
    Hooks.SwapParams params, bytes hookData)
{
    setupVARQHookValidState(e);
    vaRequireSwapOnTheBoundPool(key);

    address input = params.zeroForOne ? key.currency0 : key.currency1;
    require(input == _VARQCoreStub.ft(), "SCOPE: the swapper pays FT in, the contraction direction");
    require(params.amountSpecified > 0, "SCOPE: the swapper fixes the USDC it receives");

    bytes4 answer;
    BeforeSwapDeltaLibrary.BeforeSwapDelta delta;
    uint24 feeOverride;
    answer, delta, feeOverride = _VARQHook.beforeSwap(e, sender, key, params, hookData);
    int128 unspecified = _HelperCVL.getUnspecifiedDelta(delta);

    satisfy(answer == to_bytes4(sig:beforeSwap(address, PoolIdLibrary.PoolKey, Hooks.SwapParams, bytes).selector)
        && unspecified > 0,
        "an exact USDC output is paid for in FT through the hook");
}

// --- reverts ---

// VA-RV-01: the VARQ hook refuses every liquidity addition, whoever adds.
rule rvVaBeforeAddLiquidityRefusesEveryCall(env e, address sender, PoolIdLibrary.PoolKey key,
    Hooks.ModifyLiquidityParams params, bytes hookData)
{
    setupVARQHookValidState(e);

    _VARQHook.beforeAddLiquidity@withrevert(e, sender, key, params, hookData);
    bool reverted = lastReverted;

    assert(reverted, "no one can add liquidity to the VARQ pool");
}

// VA-RV-02: the VARQ hook refuses every afterInitialize call, a callback it does not implement.
rule rvVaAfterInitializeRefusesEveryCall(env e, address sender, PoolIdLibrary.PoolKey key, uint160 sqrtPriceX96,
    int24 tick)
{
    setupVARQHookValidState(e);

    _VARQHook.afterInitialize@withrevert(e, sender, key, sqrtPriceX96, tick);
    bool reverted = lastReverted;

    assert(reverted, "the hook implements no callback after a pool opens");
}

// VA-RV-03: the VARQ hook refuses every beforeRemoveLiquidity call, a callback it does not implement.
rule rvVaBeforeRemoveLiquidityRefusesEveryCall(env e, address sender, PoolIdLibrary.PoolKey key,
    Hooks.ModifyLiquidityParams params, bytes hookData)
{
    setupVARQHookValidState(e);

    _VARQHook.beforeRemoveLiquidity@withrevert(e, sender, key, params, hookData);
    bool reverted = lastReverted;

    assert(reverted, "the hook implements no callback before a removal");
}

// VA-RV-04: the VARQ hook refuses every afterAddLiquidity call, a callback it does not implement.
rule rvVaAfterAddLiquidityRefusesEveryCall(env e, address sender, PoolIdLibrary.PoolKey key,
    Hooks.ModifyLiquidityParams params, BalanceDeltaLibrary.BalanceDelta delta,
    BalanceDeltaLibrary.BalanceDelta feesAccrued, bytes hookData)
{
    setupVARQHookValidState(e);

    _VARQHook.afterAddLiquidity@withrevert(e, sender, key, params, delta, feesAccrued, hookData);
    bool reverted = lastReverted;

    assert(reverted, "the hook implements no callback after an addition");
}

// VA-RV-05: the VARQ hook refuses every afterRemoveLiquidity call, a callback it does not implement.
rule rvVaAfterRemoveLiquidityRefusesEveryCall(env e, address sender, PoolIdLibrary.PoolKey key,
    Hooks.ModifyLiquidityParams params, BalanceDeltaLibrary.BalanceDelta delta,
    BalanceDeltaLibrary.BalanceDelta feesAccrued, bytes hookData)
{
    setupVARQHookValidState(e);

    _VARQHook.afterRemoveLiquidity@withrevert(e, sender, key, params, delta, feesAccrued, hookData);
    bool reverted = lastReverted;

    assert(reverted, "the hook implements no callback after a removal");
}

// VA-RV-06: the VARQ hook refuses every afterSwap call, a callback it does not implement.
rule rvVaAfterSwapRefusesEveryCall(env e, address sender, PoolIdLibrary.PoolKey key, Hooks.SwapParams params,
    BalanceDeltaLibrary.BalanceDelta delta, bytes hookData)
{
    setupVARQHookValidState(e);

    _VARQHook.afterSwap@withrevert(e, sender, key, params, delta, hookData);
    bool reverted = lastReverted;

    assert(reverted, "the hook implements no callback after a swap");
}

// VA-RV-07: the VARQ hook refuses every beforeDonate call, a callback it does not implement.
rule rvVaBeforeDonateRefusesEveryCall(env e, address sender, PoolIdLibrary.PoolKey key, uint256 amount0,
    uint256 amount1, bytes hookData)
{
    setupVARQHookValidState(e);

    _VARQHook.beforeDonate@withrevert(e, sender, key, amount0, amount1, hookData);
    bool reverted = lastReverted;

    assert(reverted, "the hook implements no callback before a donation");
}

// VA-RV-08: the VARQ hook refuses every afterDonate call, a callback it does not implement.
rule rvVaAfterDonateRefusesEveryCall(env e, address sender, PoolIdLibrary.PoolKey key, uint256 amount0,
    uint256 amount1, bytes hookData)
{
    setupVARQHookValidState(e);

    _VARQHook.afterDonate@withrevert(e, sender, key, amount0, amount1, hookData);
    bool reverted = lastReverted;

    assert(reverted, "the hook implements no callback after a donation");
}

// VA-RV-09: the VARQ hook's pay-in callback refuses every caller but the protocol.
rule rvVaCallbackRefusesACallerOtherThanTheCore(env e, bytes32 id, address token, uint256 amountOwed, bytes data) {
    setupVARQHookValidState(e);

    bool callerNotCore = e.msg.sender != _VARQCoreStub;

    _VARQHook.varqCallback@withrevert(e, id, token, amountOwed, data);
    bool reverted = lastReverted;

    assert(callerNotCore => reverted, "only the core can draw a swap's input out of the PoolManager");
}

// --- access_control ---

// VA-AC-01: no caller but the PoolManager gets through any pool callback of the VARQ hook.
rule acVaOnlyThePoolManagerGetsThroughAPoolCallback(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_VA(f) } {
    setupVARQHook(e);

    bool poolCallback = VA_POOL_CALLBACK(f);
    bool callerNotPoolManager = e.msg.sender != _VARQHook.poolManager();

    f@withrevert(e, args);
    bool reverted = lastReverted;

    assert(poolCallback && callerNotPoolManager => reverted,
        "a caller other than the PoolManager cannot run a pool callback");
}
