// The parts of a real registration the round trip's starts leave free, pinned so that their examples can happen.

import "MetaVifi_round_trip_rate_rise_point_definitions.spec";

// The stable pool as the Issuer seeded it: its own settings, the tokens it holds and the depth recorded from them.
function mvTripPinTheStablePoolSeed(env e) {
    address ssHook = ghostMvOneCurrencySsammKeyHooks;
    address ft = ghostMvOneCurrencyFt;
    address rwaFiat = ghostMvOneCurrencyRwaFiat;
    // (config: config/ngn.config.toml currency.ssamm.amplification, currency.ssamm.commitment_lock)
    require(ghostSsCvlAmplification256[ssHook] == 1000 && ghostSsCvlCommitmentLock256[ssHook] == 604800,
        "SCOPE: the stable pool's amplification and its 7 day exit wait, as the config sets");
    require(ghostSsCvlTotalPending256[ssHook] == 0 && ghostSsCvlEscrowTotal0128[ssHook] == 0
        && ghostSsCvlEscrowTotal1128[ssHook] == 0,
        "SCOPE: no exit from the stable pool asked for and nothing held back from one");
    require(ghostERC20Balances128[ft][ssHook] == 13954500000000000000000000
        && ghostERC20Balances128[rwaFiat][ssHook] == 13954500000000,
        "SCOPE: the stable pool's hook holds the two legs of the seed, no more");
    // (config: config/ngn.config.toml currency.rwaFiat.decimals)
    require(ghostERC20Decimals8[rwaFiat] == 6, "SCOPE: the Issuer's own token has 6 decimals, as the config sets");
    require(readDSsAMMMathCVL(13954500000000000000000000, 13954500000000000000000000, 1000)
        == 27909000000000000000000000,
        "SAFE: the depth of two equal legs is their sum at any amplification, by the pool's own formula");
    require(_MetaVifi.genesisDOfView(e, ghostMvCurrencyIdOne) == 27909000000000000000000000,
        "SCOPE: the depth recorded at the seed is the seed's own");
}

// An address a deployed contract or a user can have: no precompile and none of the core's libraries.
function mvTripIsAPlainAddress(address a) returns bool {
    return to_mathint(a) > 65535 && !DB_CORE_LIBRARY(a);
}

// The tokens, the PoolManager, the hooks and the rate source, each a contract of its own.
function mvTripPinTheContractsApart() {
    address pm = _MetaVifi.poolManager();
    address usdc = _MetaVifi.usdc();
    address rwaFiat = ghostMvOneCurrencyRwaFiat;
    address rateSource = ghostMvOneCurrencyRateSource;
    address vpHook = ghostMvOneCurrencyVpammKeyHooks;
    address ssHook = ghostMvOneCurrencySsammKeyHooks;
    address varqHook = ghostMvOneCurrencyVarqKeyHooks;
    require(mvTripIsAPlainAddress(usdc) && mvTripIsAPlainAddress(pm) && mvTripIsAPlainAddress(rwaFiat)
        && mvTripIsAPlainAddress(ghostMvOneCurrencyFt) && mvTripIsAPlainAddress(ghostMvOneCurrencyRt)
        && mvTripIsAPlainAddress(rateSource) && mvTripIsAPlainAddress(vpHook) && mvTripIsAPlainAddress(ssHook)
        && mvTripIsAPlainAddress(varqHook),
        "SCOPE: no token, hook or neighbour of the core is one of its libraries or a precompile");
    require(rwaFiat != usdc && rwaFiat != pm && rwaFiat != vpHook && rwaFiat != ssHook && rwaFiat != varqHook
        && rwaFiat != rateSource,
        "SCOPE: the Issuer's own token is not the USDC, the PoolManager, a hook or the rate source");
    require(usdc != vpHook && usdc != ssHook && usdc != varqHook, "SCOPE: the USDC is not a hook");
    require(varqHook != pm && varqHook != _MetaVifi && vpHook != _MetaVifi && ssHook != _MetaVifi,
        "SCOPE: no hook is the core, and the third hook is not the PoolManager");
}

// An address that is none of the scene's tokens, hooks and contracts.
function mvTripIsItsOwnAddress(address a) returns bool {
    return mvTripIsAPlainAddress(a) && a != _MetaVifi && a != _MetaVifi.usdc() && a != _MetaVifi.poolManager()
        && a != ghostMvOneCurrencyFt && a != ghostMvOneCurrencyRt && a != ghostMvOneCurrencyRwaFiat
        && a != ghostMvOneCurrencyVpammKeyHooks && a != ghostMvOneCurrencySsammKeyHooks
        && a != ghostMvOneCurrencyVarqKeyHooks && a != ghostMvOneCurrencyRateSource
        && a != ghostMvVenueOne && a != ghostMvVenueTwo;
}

// The core's keeper, factory and vault and the caller, four addresses of their own.
function mvTripPinTheRoles(address caller) {
    address keeper = ghostMvKeeper;
    address factory = ghostMvFactory;
    address vault = ghostMvVault;
    require(mvTripIsItsOwnAddress(keeper) && mvTripIsItsOwnAddress(factory) && mvTripIsItsOwnAddress(vault)
        && mvTripIsItsOwnAddress(caller) && keeper != factory && keeper != vault && keeper != caller
        && factory != vault && factory != caller && vault != caller,
        "SCOPE: the keeper, the factory, the vault and the caller are four addresses of their own");
    require(ghostSsCvlKeeper[ghostMvOneCurrencySsammKeyHooks] == keeper,
        "SCOPE: the stable pool's hook takes the core's own keeper");
}

// Every field above and the deployment's own limits, for a trade from the registration's books or a purchase's.
function mvTripPinTheRestOfTheRegistration(env e) {
    mvTripPinTheStablePoolSeed(e);
    mvTripPinTheContractsApart();
    mvTripPinTheRoles(e.msg.sender);
    // (config: config.toml ayc.ramp.initial_bps, ayc.ramp.step_bps, ayc.ramp.ceiling_bps, ayc.ramp.window)
    require(ghostMvAycRampInitialBps256 == 500 && ghostMvAycRampStepBps256 == 500
        && ghostMvAycRampCeilingBps256 == 4000 && ghostMvAycRampWindow256 == 604800,
        "SCOPE: the limits on a venue's cap at the deployment's config");
    // (config: config.toml termination.theta_min_floor, core.rr_max, governance.windows.pause_max)
    require(_MetaVifi.thetaMinFloor() == 10000000000000000 && _MetaVifi.rrMax() == 1500000000000000000
        && _MetaVifi.pauseMax() == 604800,
        "SCOPE: the core's constructor values at the deployment's config");
    // (config: config.toml governance.windows.defend_window, governance.caps.defend_cap_bps)
    require(_MetaVifi.defendWindow(e) == 86400 && _MetaVifi.defendCapBps(e) == 2500,
        "SCOPE: the defend window and cap at the deployment's config");
    require(ghostMvOneRentPerShare256 == 0, "SCOPE: no rent accrued yet, as a registration leaves it");
}
