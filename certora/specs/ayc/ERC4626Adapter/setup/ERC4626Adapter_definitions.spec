// The helper functions of the ERC4626Adapter valid state spec, which imports this file.

// The family's rule body reaches this instance's setup through this name: the floor, the guard and the models.
function setupBaseAYCAdapterInstance(env e) {
    setupERC4626Adapter(e);
}

// The valid state is the setup plus what the constructor checks of its immutables, each an invariant below. The
// asset is the vault model's ghost, so every spec importing this file imports the scene's solo layer too.
function setupBaseAYCAdapterValidState(env e) {
    setupBaseAYCAdapterInstance(e);
    requireInvariant vaultAssetIsTheAdaptersUsdc();
    requireInvariant adapterCoreAndUsdcAreNonzero();
}
