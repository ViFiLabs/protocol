// The PoolManager model's removal tie for a scene that compiles no core: no position of the core, so nothing to tie.

function pmCoreRemovalBeforeCVL(address caller, address currency0, address currency1, mathint liquidityDelta)
    returns bool {
    return false;
}

function pmCoreRemovalPaysItsLegsCVL(address currency0, mathint principal0, mathint principal1) returns bool {
    return true;
}
