import "../../shared/env.spec";
import "../../hooks/VARQHook/setup/VARQHook_base.spec";
import "../../MetaVifi/setup/MetaVifi_base.spec";
import "../../MetaVifi/setup/currency/MetaVifi_currency_single.spec";
// The core's sound single currency layer: its heavy libraries are answered by the blocks that layer alone chooses.
import "../../MetaVifi/setup/core/MetaVifi_cw3.spec";
// The core's neighbours other than the compiled hook, answered by their models: the ssAMM hook, the rate source, the
// listed venues and the PoolManager. No VARQ hook or payer model: the hook runs as code and pays the core's callback.
import "../../hooks/ssAMMHook/setup/ssAMMHook_cvl.spec";
import "../../oracle/OracleGate/setup/OracleGate_cvl.spec";
import "../../ayc/BaseAYCAdapter/setup/BaseAYCAdapter_cvl.spec";
import "../../shared/models/PoolManager_cvl.spec";

methods {
    function _MetaVifi.currency(bytes32) external returns (DataTypes.Currency) envfree;
    function _MetaVifi.usdc() external returns (address) envfree;
    function _MetaVifi.poolManager() external returns (address) envfree;
    function VARQHookHarness.usdc() external returns (address) envfree;
    function VARQHookHarness.poolManager() external returns (address) envfree;

    // SAFE: the core calls back its own caller, here only the hook, so the payer is the compiled hook
    function _.varqCallback(bytes32, address, uint256, bytes) external => DISPATCHER(true) UNRESOLVED;
}

function setupVARQHookLinkedMetaVifi(env e) {
    setupVARQHook(e);
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    require(e.msg.sender != _MetaVifi,
        "SCOPE: the linked core never opens a transaction, its calls into the hook run inside its own code");
    require(ghostVaCurrencyId == ghostMvCurrencyIdsElements[0],
        "TRUSTED: the factory binds the hook to the id it registers the currency under (ViFiFactory.createCurrency)");
    require(_MetaVifi.currency(ghostVaCurrencyId).varqKey.hooks == _VARQHook,
        "TRUSTED: the factory registers the currency with this hook on its VARQ pool");
    require(ghostVaBoundKeyCurrencyZero == ghostMvOneCurrencyVarqKeyCurrency0
        && ghostVaBoundKeyCurrencyOne == ghostMvOneCurrencyVarqKeyCurrency1
        && ghostVaBoundKeyFee24 == ghostMvOneCurrencyVarqKeyFee24
        && ghostVaBoundKeyTickSpacing24 == ghostMvOneCurrencyVarqKeyTickSpacing24
        && ghostVaBoundKeyHooks == ghostMvOneCurrencyVarqKeyHooks,
        "TRUSTED: the factory initializes the registered VARQ pool, the one key the hook binds");
    require(_VARQHook.usdc() == _MetaVifi.usdc(),
        "TRUSTED: the deploy builds the hook over the core's own USDC");
    require(_VARQHook.poolManager() == _MetaVifi.poolManager(),
        "TRUSTED: the deploy builds the hook and the core over one PoolManager");
    setupMetaVifiNeighbours();
    setupVARQHookLinkedMetaVifiNeighbours();
}

// The core's neighbours by their models, from the one currency's scalar mirrors: the PoolManager and its vpAMM pool,
// the listed venues, the two legs, the rate source and the ssAMM hook. The core's valid state library calls it too.
function setupMetaVifiNeighbours() {
    address pm = _MetaVifi.poolManager();
    address usdc = _MetaVifi.usdc();
    address ft = ghostMvOneCurrencyFt;
    address rt = ghostMvOneCurrencyRt;
    address rwaFiat = ghostMvOneCurrencyRwaFiat;
    address rateSource = ghostMvOneCurrencyRateSource;
    address ssHook = ghostMvOneCurrencySsammKeyHooks;
    setupPoolManager(pm);
    setupAycVenues(_MetaVifi, usdc);
    require(ghostMvVenueOne == _AycVenueA && ghostMvVenueTwo == _AycVenueB,
        "SCOPE: the two pinned venues are the two stand in venues, the contracts every listed venue dispatches onto");
    require(usdc != _MetaVifi && pm != _MetaVifi && pm != usdc && !AYC_VENUE_STAND_IN(pm),
        "SCOPE: the USDC and the PoolManager are contracts of their own, apart from the core and the two venues");
    require(forall mathint i. 0 <= i && i < ghostMvAycVenuesLength
        => AYC_VENUE_STAND_IN(ghostMvAycVenuesElements[i]),
        "UNSAFE: every listed venue is one of the two stand in venues, so at most two are listed, the bounded regime");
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
    setupOracleGateCvl(rateSource, ghostMvCurrencyIdsElements[0]);
    setupssAMMHookCVL(ssHook, _MetaVifi, ghostMvOneCurrencySsammKeyCurrency0, ghostMvOneCurrencySsammKeyCurrency1,
        ghostMvOneCurrencySsammKeyFee24, ghostMvOneCurrencySsammKeyTickSpacing24);
    setupPoolManagerPoolInitialized(pm, ghostMvOneCurrencyVpammKeyCurrency0, ghostMvOneCurrencyVpammKeyCurrency1,
        require_uint24(ghostMvOneCurrencyVpammKeyFee24), require_int24(ghostMvOneCurrencyVpammKeyTickSpacing24),
        ghostMvOneCurrencyVpammKeyHooks);
    setupPoolManagerVpammPool(pm, ghostMvOneCurrencyVpammKeyCurrency0, ghostMvOneCurrencyVpammKeyCurrency1,
        require_uint24(ghostMvOneCurrencyVpammKeyFee24), require_int24(ghostMvOneCurrencyVpammKeyTickSpacing24),
        ghostMvOneCurrencyVpammKeyHooks);
}

// The hook's side of the models: every rule enters at the hook's swap callback, which the PoolManager runs only
// inside an open lock, and the tokens and the PoolManager sit apart from the compiled contracts.
function setupVARQHookLinkedMetaVifiNeighbours() {
    address pm = _MetaVifi.poolManager();
    address usdc = _MetaVifi.usdc();
    require(pm != _VARQHook && pm != _HelperCVL,
        "TRUSTED: the deployment wires a PoolManager other than the hook");
    require(usdc != _VARQHook && usdc != _HelperCVL
        && ghostMvOneCurrencyFt != _VARQHook && ghostMvOneCurrencyFt != _HelperCVL
        && ghostMvOneCurrencyRt != _VARQHook && ghostMvOneCurrencyRt != _HelperCVL
        && ghostMvOneCurrencyRwaFiat != _VARQHook && ghostMvOneCurrencyRwaFiat != _HelperCVL
        && ghostMvOneCurrencyRateSource != _VARQHook && ghostMvOneCurrencyRateSource != _HelperCVL,
        "TRUSTED: the core's tokens and rate source are deployed apart from the hook");
    require(ghostMvOneCurrencySsammKeyHooks != _VARQHook && ghostMvOneCurrencySsammKeyHooks != _HelperCVL,
        "TRUSTED: the factory deploys the currency's ssAMM hook and its VARQ hook as two contracts");
    setupPoolManagerUnlocked(pm);
}
