// The vault's two views the core reads in AirlockLib.checkDepthWindow, answered free. Own file: the twin runners' import.

// AirlockLib.checkDepthWindow, a library call of the core, reads the vault's fees() and eligibleUnstruckEpoch() on
// addDepth and removeDepth; unmodelled, the calls end as AUTO havoc rows. Each is answered free, with no state change.
methods {
    // SAFE: a view of the vault's four fee rates (VifiUSDC.fees, storage reads only), answered free
    function _.fees() external => NONDET UNRESOLVED;

    // SAFE: whether an epoch is eligible and unstruck (VifiUSDC.eligibleUnstruckEpoch, storage reads), answered free
    function _.eligibleUnstruckEpoch() external => NONDET UNRESOLVED;
}
