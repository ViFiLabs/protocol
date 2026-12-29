// The families the VARQHook wide rules spec names, which imports this file.

// The seven pool callbacks the hook leaves to BaseHook, whose default reverts HookNotImplemented.
definition VA_UNIMPLEMENTED_CALLBACK(method f) returns bool =
    f.selector == sig:afterInitialize(address, PoolIdLibrary.PoolKey, uint160, int24).selector
    || f.selector == sig:beforeRemoveLiquidity(address, PoolIdLibrary.PoolKey, Hooks.ModifyLiquidityParams,
        bytes).selector
    || f.selector == sig:afterAddLiquidity(address, PoolIdLibrary.PoolKey, Hooks.ModifyLiquidityParams,
        BalanceDeltaLibrary.BalanceDelta, BalanceDeltaLibrary.BalanceDelta, bytes).selector
    || f.selector == sig:afterRemoveLiquidity(address, PoolIdLibrary.PoolKey, Hooks.ModifyLiquidityParams,
        BalanceDeltaLibrary.BalanceDelta, BalanceDeltaLibrary.BalanceDelta, bytes).selector
    || f.selector == sig:afterSwap(address, PoolIdLibrary.PoolKey, Hooks.SwapParams,
        BalanceDeltaLibrary.BalanceDelta, bytes).selector
    || f.selector == sig:beforeDonate(address, PoolIdLibrary.PoolKey, uint256, uint256, bytes).selector
    || f.selector == sig:afterDonate(address, PoolIdLibrary.PoolKey, uint256, uint256, bytes).selector;

// The hook's whole permission set, all fourteen flags: the four it asks for and the ten it does not.
function vaPermissionSetIsTheHooksOwn(Hooks.Permissions p) returns bool {
    return p.beforeInitialize && p.beforeAddLiquidity && p.beforeSwap && p.beforeSwapReturnDelta
        && !p.afterInitialize && !p.beforeRemoveLiquidity && !p.afterAddLiquidity && !p.afterRemoveLiquidity
        && !p.afterSwap && !p.beforeDonate && !p.afterDonate
        && !p.afterSwapReturnDelta && !p.afterAddLiquidityReturnDelta && !p.afterRemoveLiquidityReturnDelta;
}
