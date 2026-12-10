// The families the ssAMMHook wide rules spec names, which imports this file.

// The six pool callbacks the hook leaves to BaseHook, whose default reverts HookNotImplemented.
definition SS_UNIMPLEMENTED_CALLBACK(method f) returns bool =
    f.selector == sig:afterInitialize(address, PoolIdLibrary.PoolKey, uint160, int24).selector
    || f.selector == sig:afterAddLiquidity(address, PoolIdLibrary.PoolKey, Hooks.ModifyLiquidityParams,
        BalanceDeltaLibrary.BalanceDelta, BalanceDeltaLibrary.BalanceDelta, bytes).selector
    || f.selector == sig:afterRemoveLiquidity(address, PoolIdLibrary.PoolKey, Hooks.ModifyLiquidityParams,
        BalanceDeltaLibrary.BalanceDelta, BalanceDeltaLibrary.BalanceDelta, bytes).selector
    || f.selector == sig:afterSwap(address, PoolIdLibrary.PoolKey, Hooks.SwapParams,
        BalanceDeltaLibrary.BalanceDelta, bytes).selector
    || f.selector == sig:beforeDonate(address, PoolIdLibrary.PoolKey, uint256, uint256, bytes).selector
    || f.selector == sig:afterDonate(address, PoolIdLibrary.PoolKey, uint256, uint256, bytes).selector;

// The six entries only the bound core may call: the four Guarantor doors and the sweep behind _onlyCore, and the
// rent settlement behind its own check.
definition SS_CORE_ONLY_ENTRY(method f) returns bool =
    f.selector == sig:addLiquidity(BaseCustomAccounting.AddLiquidityParams).selector
    || f.selector == sig:requestRemoveLiquidity(address, uint256).selector
    || f.selector == sig:removeLiquidity(BaseCustomAccounting.RemoveLiquidityParams).selector
    || f.selector == sig:claimBook(address).selector
    || f.selector == sig:sweep(address, address).selector
    || f.selector == sig:settleRent(address).selector;

// The hook's whole permission set, all fourteen flags: the five it asks for and the nine it does not.
function ssPermissionSetIsTheHooksOwn(Hooks.Permissions p) returns bool {
    return p.beforeInitialize && p.beforeAddLiquidity && p.beforeRemoveLiquidity && p.beforeSwap
        && p.beforeSwapReturnDelta
        && !p.afterInitialize && !p.afterAddLiquidity && !p.afterRemoveLiquidity && !p.afterSwap
        && !p.beforeDonate && !p.afterDonate
        && !p.afterSwapReturnDelta && !p.afterAddLiquidityReturnDelta && !p.afterRemoveLiquidityReturnDelta;
}
