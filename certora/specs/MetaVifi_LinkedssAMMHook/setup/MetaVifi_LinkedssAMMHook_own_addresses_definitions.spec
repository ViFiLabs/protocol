// Every contract and role of the scene at an address of its own, for the examples that start from a real deployment.

import "../../MetaVifi/setup/core/MetaVifi_deployment_bounds.spec";

// An address a deployed contract can have: no precompile and none of the core's libraries.
definition MS_PLAIN_ADDRESS(address a) returns bool = to_mathint(a) > 65535 && !DB_CORE_LIBRARY(a);

// The tokens, the PoolManager, the hooks and the rate source, each a contract of its own.
function msNeighboursApart() {
    address pm = _MetaVifi.poolManager();
    address usdc = _MetaVifi.usdc();
    address rwaFiat = ghostMvOneCurrencyRwaFiat;
    address rateSource = ghostMvOneCurrencyRateSource;
    address vpHook = ghostMvOneCurrencyVpammKeyHooks;
    address varqHook = ghostMvOneCurrencyVarqKeyHooks;
    require(MS_PLAIN_ADDRESS(usdc) && MS_PLAIN_ADDRESS(pm) && MS_PLAIN_ADDRESS(rwaFiat)
        && MS_PLAIN_ADDRESS(ghostMvOneCurrencyFt) && MS_PLAIN_ADDRESS(ghostMvOneCurrencyRt)
        && MS_PLAIN_ADDRESS(rateSource) && MS_PLAIN_ADDRESS(vpHook) && MS_PLAIN_ADDRESS(_ssAMMHook)
        && MS_PLAIN_ADDRESS(varqHook),
        "SCOPE: no token, hook or neighbour of the core is one of its libraries or a precompile");
    require(rwaFiat != usdc && rwaFiat != pm && rwaFiat != vpHook && rwaFiat != _ssAMMHook && rwaFiat != varqHook
        && rwaFiat != rateSource,
        "SCOPE: the Issuer's own token is not the USDC, the PoolManager, a hook or the rate source");
    require(usdc != vpHook && usdc != _ssAMMHook && usdc != varqHook, "SCOPE: the USDC is not a hook");
    require(pm != vpHook && pm != _ssAMMHook && pm != varqHook && pm != usdc,
        "SCOPE: the PoolManager is neither a hook nor the USDC");
    require(vpHook != _MetaVifi && vpHook != _HelperCVL && !AYC_VENUE_STAND_IN(vpHook)
        && varqHook != _MetaVifi && varqHook != _HelperCVL && !AYC_VENUE_STAND_IN(varqHook),
        "SCOPE: neither of the other two hooks is the core or a venue");
}

// An address that is none of the scene's tokens, hooks and contracts.
function msIsItsOwnAddress(address a) returns bool {
    return MS_PLAIN_ADDRESS(a) && a != _MetaVifi && a != _ssAMMHook && a != _HelperCVL
        && a != _MetaVifi.usdc() && a != _MetaVifi.poolManager()
        && a != ghostMvOneCurrencyFt && a != ghostMvOneCurrencyRt && a != ghostMvOneCurrencyRwaFiat
        && a != ghostMvOneCurrencyVpammKeyHooks && a != ghostMvOneCurrencyVarqKeyHooks
        && a != ghostMvOneCurrencyRateSource && a != ghostMvVenueOne && a != ghostMvVenueTwo;
}

// All of them apart, and the core's keeper, factory and vault. The caller is left alone: it can be the keeper.
function msEveryContractApart() {
    msNeighboursApart();
    require(msIsItsOwnAddress(ghostMvKeeper) && msIsItsOwnAddress(ghostMvFactory) && msIsItsOwnAddress(ghostMvVault)
        && ghostMvKeeper != ghostMvFactory && ghostMvKeeper != ghostMvVault && ghostMvFactory != ghostMvVault,
        "SCOPE: the keeper, the factory and the vault are three contracts of their own");
}
