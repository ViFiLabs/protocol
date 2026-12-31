// The neighbour models of every solo MetaVifi scene: rate source, ssAMM hook, venues, PoolManager, governance.

import "../MetaVifi_base.spec";
import "../../../oracle/OracleGate/setup/OracleGate_cvl.spec";
import "../../../hooks/ssAMMHook/setup/ssAMMHook_cvl.spec";
import "../../../ayc/BaseAYCAdapter/setup/BaseAYCAdapter_cvl.spec";
import "../../../shared/models/PoolManager_cvl.spec";
import "../../../shared/models/VifiGovernance_cvl.spec";

methods {
    function _MetaVifi.poolManager() external returns (address) envfree;
    function _MetaVifi.usdc() external returns (address) envfree;
}

// The neighbours no currency names: the PoolManager and the venues the core lists.
function setupMetaVifiCoreNeighbours() {
    address pm = _MetaVifi.poolManager();
    address usdc = _MetaVifi.usdc();
    setupPoolManager(pm);
    setupAycVenues(_MetaVifi, usdc);
    require(ghostMvVenueOne == _AycVenueA && ghostMvVenueTwo == _AycVenueB,
        "SCOPE: the two pinned venues are the two stand in venues, the contracts every listed venue dispatches onto");
    require(usdc != _MetaVifi && pm != _MetaVifi && pm != usdc && !AYC_VENUE_STAND_IN(pm),
        "SCOPE: the USDC and the PoolManager are contracts of their own, apart from the core and the two venues");
    require(forall mathint i. 0 <= i && i < ghostMvAycVenuesLength
        => AYC_VENUE_STAND_IN(ghostMvAycVenuesElements[i]),
        "UNSAFE: every listed venue is one of the two stand in venues, so at most two are listed, the bounded regime");
}

// The neighbours one registered currency names: its two legs, its rate source, its ssAMM hook and its vpAMM pool.
function setupMetaVifiCurrencyNeighbours(bytes32 id, address ft, address rt, address rwaFiat, address rateSource,
    address ssHook, address ss0, address ss1, mathint ssFee, mathint ssTickSpacing,
    address vp0, address vp1, mathint vpFee, mathint vpTickSpacing, address vpHook, bool ftIsCurrency0)
{
    address pm = _MetaVifi.poolManager();
    address usdc = _MetaVifi.usdc();
    setupSplitLeg(ft, _MetaVifi);
    setupSplitLeg(rt, _MetaVifi);
    require(ft != rt && ft != usdc && rt != usdc,
        "TRUSTED: the factory makes both legs fresh, apart from each other and the USDC (ViFiFactory.createCurrency)");
    require(rwaFiat != ft && rwaFiat != rt,
        "TRUSTED: the legs are made after the Curator names rwaFiat, so neither is it (ViFiFactory.createCurrency)");
    // The rwaFiat stays unpinned apart from the USDC, as the factory leaves that pair unchecked; it stays reachable
    require(ft != _MetaVifi && rt != _MetaVifi && rwaFiat != _MetaVifi && rateSource != _MetaVifi
        && !AYC_VENUE_STAND_IN(ft) && !AYC_VENUE_STAND_IN(rt) && !AYC_VENUE_STAND_IN(rwaFiat)
        && !AYC_VENUE_STAND_IN(rateSource) && !AYC_VENUE_STAND_IN(ssHook),
        "TRUSTED: the factory deploys legs and hook, the Curator names rwaFiat and rate source, none is core or venue");
    require((ss0 == ft && ss1 == rwaFiat) || (ss0 == rwaFiat && ss1 == ft),
        "TRUSTED: registerCurrency's _checkKeys keys the ssAMM pool on the FT and the rwaFiat (AirlockLib._checkKeys)");
    require((vp0 == ft && vp1 == rt) || (vp0 == rt && vp1 == ft),
        "TRUSTED: registerCurrency's _checkKeys keys the vpAMM pool on the FT and the RT (AirlockLib._checkKeys)");
    require(ftIsCurrency0 == (vp0 == ft),
        "TRUSTED: registerCurrency's _checkKeys ties ftIsCurrency0 to the vpAMM key order (AirlockLib._checkKeys)");
    require(ssHook != pm && vpHook != pm,
        "TRUSTED: ViFiFactory admits only its beacons' proxies as these hooks (isProxy), and the PoolManager is none");
    setupOracleGateCvl(rateSource, id);
    setupssAMMHookCVL(ssHook, _MetaVifi, ss0, ss1, ssFee, ssTickSpacing);
    setupPoolManagerPoolInitialized(pm, vp0, vp1, require_uint24(vpFee), require_int24(vpTickSpacing), vpHook);
    setupPoolManagerVpammPool(pm, vp0, vp1, require_uint24(vpFee), require_int24(vpTickSpacing), vpHook);
}
