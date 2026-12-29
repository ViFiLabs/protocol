// The helper functions of the vpAMMHook properties spec, which imports this file.

// The three parties the deployment builds the hook between: the PoolManager and the core are its constructor
// arguments, and the factory is deployed afterwards over the hook (Deploy.genesis).
function vpRequireDistinctDeployment(address poolManager, address core) {
    require(poolManager != core && poolManager != ghostMvCvlFactory && core != ghostMvCvlFactory,
        "TRUSTED: the deploy script builds the three apart");
}
