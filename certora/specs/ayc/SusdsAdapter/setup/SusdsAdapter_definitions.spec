// The helper functions of the SusdsAdapter valid state spec, which imports this file.

// The family's rule body reaches this instance's setup through this name: the floor, the guard and the models.
function setupBaseAYCAdapterInstance(env e) {
    setupSusdsAdapter(e);
}

// The valid state is the setup plus what the constructor checks or writes of its immutables, each an invariant below.
function setupBaseAYCAdapterValidState(env e) {
    setupBaseAYCAdapterInstance(e);
    requireInvariant premiumBoundIsAtMostTheMaximum();
    requireInvariant adapterUsdcIsTheBaseUsdc();
    requireInvariant adapterCoreIsNonzero();
}
