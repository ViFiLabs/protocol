import "../../shared/env.spec";
import "../../MetaVifi/setup/MetaVifi_base.spec";
import "../../MetaVifi/setup/currency/MetaVifi_currency_single.spec";
// The core's sound single currency layer: its heavy libraries are answered by the blocks that layer alone chooses.
import "../../MetaVifi/setup/core/MetaVifi_cw3.spec";
import "../../hooks/ssAMMHook/setup/ssAMMHook_base.spec";
// The core's neighbours other than the compiled hook, answered by their models: the rate source, the listed venues,
// the PoolManager, the governance and the VARQ payer. No ssAMM hook model is imported: the hook runs as code.
import "../../oracle/OracleGate/setup/OracleGate_cvl.spec";
import "../../ayc/BaseAYCAdapter/setup/BaseAYCAdapter_cvl.spec";
import "../../shared/models/PoolManager_cvl.spec";
import "../../shared/models/VifiGovernance_cvl.spec";
import "../../shared/models/VARQCallback_cvl.spec";

methods {
    function _MetaVifi.currency(bytes32) external returns (DataTypes.Currency) envfree;
    function _MetaVifi.poolManager() external returns (address) envfree;
    function _MetaVifi.usdc() external returns (address) envfree;
    function ssAMMHookHarness.poolManager() external returns (address) envfree;

    // SAFE: the core reaches the hook through the stored ssammKey.hooks address, which the setup pins to the hook
    function _.addLiquidity(BaseCustomAccounting.AddLiquidityParams) external => DISPATCHER(true) UNRESOLVED;

    // SAFE: dispatched onto the compiled hook the setup pins as ssammKey.hooks, the one contract with this door
    function _.requestRemoveLiquidity(address, uint256) external => DISPATCHER(true) UNRESOLVED;

    // SAFE: dispatched onto the compiled hook the setup pins as ssammKey.hooks, the one contract with this door
    function _.removeLiquidity(BaseCustomAccounting.RemoveLiquidityParams) external => DISPATCHER(true) UNRESOLVED;

    // SAFE: dispatched onto the compiled hook the setup pins as ssammKey.hooks, the one contract with this door
    function _.claimBook(address) external => DISPATCHER(true) UNRESOLVED;

    // SAFE: dispatched onto the compiled hook the setup pins as ssammKey.hooks, the one contract with this door
    function _.sweep(address, address) external => DISPATCHER(true) UNRESOLVED;

    // SAFE: dispatched onto the compiled hook the setup pins as ssammKey.hooks, the one contract with this door
    function _.settleRent(address) external => DISPATCHER(true) UNRESOLVED;

    // SAFE: dispatched onto the compiled hook the setup pins as ssammKey.hooks, the one contract with this view
    function _.shares(address) external => DISPATCHER(true) UNRESOLVED;

    // SAFE: dispatched onto the compiled hook the setup pins as ssammKey.hooks, the one contract with this view
    function _.totalShares() external => DISPATCHER(true) UNRESOLVED;

    // SAFE: dispatched onto the compiled hook the setup pins as ssammKey.hooks, the one contract with this view
    function _.reserves() external => DISPATCHER(true) UNRESOLVED;

    // SAFE: dispatched onto the compiled hook the setup pins as ssammKey.hooks, the one contract with this view
    function _.wadScales() external => DISPATCHER(true) UNRESOLVED;

    // SAFE: dispatched onto the compiled hook the setup pins as ssammKey.hooks, the one contract with this view
    function _.amplification() external => DISPATCHER(true) UNRESOLVED;

    // SAFE: dispatched onto the compiled hook the setup pins as ssammKey.hooks, the one contract with this view
    function _.invariantD() external => DISPATCHER(true) UNRESOLVED;

    // UNSAFE: markYield, writeDown, realizeForLoss, declareTermination and enforceTermination leave this joint scene
    function _MetaVifi.markYield() external returns (uint256) => NONDET DELETE;
    function _MetaVifi.writeDown(address, uint256, bytes32) external => NONDET DELETE;
    function _MetaVifi.realizeForLoss() external returns (uint256, uint256) => NONDET DELETE;
    function _MetaVifi.declareTermination(bytes32) external returns (uint256) => NONDET DELETE;
    function _MetaVifi.enforceTermination(bytes32) external returns (DataTypes.ThetaOutcome, uint256) => NONDET DELETE;

    // UNSAFE: registerCurrency leaves this joint scene; the registry is a pre state, the hook's one currency
    function _MetaVifi.registerCurrency(bytes32, DataTypes.Currency, GenesisMath.Genesis, uint256) external
        => NONDET DELETE;

    // UNSAFE: putFloat, drawFloat, accrueManagerFee, reserveFloat and releaseFloat leave this joint scene
    function _MetaVifi.putFloat(uint256) external => NONDET DELETE;
    function _MetaVifi.drawFloat(uint256) external returns (uint256) => NONDET DELETE;
    function _MetaVifi.accrueManagerFee(uint256) external returns (uint256) => NONDET DELETE;
    function _MetaVifi.reserveFloat(uint256) external returns (uint256) => NONDET DELETE;
    function _MetaVifi.releaseFloat(uint256) external => NONDET DELETE;

    // UNSAFE: pause, cosignTermination, setVault, setFactory and setKeeper leave this joint scene
    function _MetaVifi.pause(bool, bytes32, uint256) external => NONDET DELETE;
    function _MetaVifi.cosignTermination(bytes32) external => NONDET DELETE;
    function _MetaVifi.setVault(address) external => NONDET DELETE;
    function _MetaVifi.setFactory(address) external => NONDET DELETE;
    function _MetaVifi.setKeeper(address) external => NONDET DELETE;

    // UNSAFE: listAdapter, stepAdapterCap, delistAdapter, forceDelistAdapter, deployIdle, collectManagerFee leave here
    function _MetaVifi.listAdapter(address, DataTypes.AdmissionParams) external => NONDET DELETE;
    function _MetaVifi.stepAdapterCap(address, uint256, uint256, uint256) external => NONDET DELETE;
    function _MetaVifi.delistAdapter(address) external => NONDET DELETE;
    function _MetaVifi.forceDelistAdapter(address) external => NONDET DELETE;
    function _MetaVifi.deployIdle(address, uint256) external => NONDET DELETE;
    function _MetaVifi.collectManagerFee(address, uint256) external => NONDET DELETE;

    // UNSAFE: pushToHub, pullFromHub, addDepth, removeDepth, deployHubToHeadroom and convertExcessHeadroom are cut here
    function _MetaVifi.pushToHub(bytes32, uint256) external => NONDET DELETE;
    function _MetaVifi.pullFromHub(bytes32, uint256) external => NONDET DELETE;
    function _MetaVifi.addDepth(bytes32, uint256) external returns (uint256, uint256) => NONDET DELETE;
    function _MetaVifi.removeDepth(bytes32, uint256) external returns (uint256, uint256) => NONDET DELETE;
    function _MetaVifi.deployHubToHeadroom(bytes32, uint256) external => NONDET DELETE;
    function _MetaVifi.convertExcessHeadroom(bytes32) external returns (uint256) => NONDET DELETE;

    // UNSAFE: setOtcFloors and claimFiat leave this joint scene
    function _MetaVifi.setOtcFloors(bytes32, uint256, uint256) external => NONDET DELETE;
    function _MetaVifi.claimFiat(bytes32, uint256) external returns (uint256) => NONDET DELETE;
}

function setupMetaVifiLinkedssAMMHook(env e) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupssAMMHook(e);
    // Proved in the hook's own base case, which runs its constructor; this base case builds the core only.
    require(_ssAMMHook.amplification() > 0,
        "UNSAFE: the hook's amplification is positive, unproven past the ssAMMHook scene (SS-VS-14)");
    require(e.msg.sender != _ssAMMHook,
        "SCOPE: the linked hook never opens a transaction, its calls into the core run inside its own code");
    require(ghostSsCurrencyId == ghostMvCurrencyIdsElements[0],
        "TRUSTED: the factory binds the hook to the id it registers the currency under (createCurrency)");
    require(_MetaVifi.currency(ghostSsCurrencyId).ssammKey.hooks == _ssAMMHook,
        "TRUSTED: the factory registers the currency with this hook on its ssAMM pool, bound to that id");
    require(_ssAMMHook.poolManager() == _MetaVifi.poolManager(),
        "TRUSTED: the deploy builds the hook and the core over one PoolManager");
    setupMetaVifiNeighbours();
    setupMetaVifiLinkedssAMMHookNeighbours();
}

// The neighbours no currency names: the PoolManager and the venues the core lists. The core's valid state library
// calls this function in its preserved blocks while no currency is registered, for a spec of this scene to import.
function setupMetaVifiCoreNeighbours() {
    address pm = _MetaVifi.poolManager();
    address usdc = _MetaVifi.usdc();
    setupPoolManager(pm);
    setupAycVenues(_MetaVifi, usdc);
    require(ghostMvVenueOne == _AycVenueA && ghostMvVenueTwo == _AycVenueB,
        "SCOPE: the two pinned venues are the two stand in venues, which every listed venue dispatches onto");
    require(usdc != _MetaVifi && pm != _MetaVifi && pm != usdc && !AYC_VENUE_STAND_IN(pm),
        "SCOPE: the USDC and the PoolManager are contracts of their own, apart from the core and both venues");
    require(forall mathint i. 0 <= i && i < ghostMvAycVenuesLength
        => AYC_VENUE_STAND_IN(ghostMvAycVenuesElements[i]),
        "UNSAFE: every listed venue is one of the two stand in venues, so at most two are listed");
}

// The core's neighbours by their models, from the one currency's scalar mirrors: the PoolManager and its vpAMM pool,
// the listed venues, the two legs and the rate source. The core's valid state library calls it too.
function setupMetaVifiNeighbours() {
    address pm = _MetaVifi.poolManager();
    address usdc = _MetaVifi.usdc();
    address ft = ghostMvOneCurrencyFt;
    address rt = ghostMvOneCurrencyRt;
    address rwaFiat = ghostMvOneCurrencyRwaFiat;
    address rateSource = ghostMvOneCurrencyRateSource;
    setupMetaVifiCoreNeighbours();
    setupSplitLeg(ft, _MetaVifi);
    setupSplitLeg(rt, _MetaVifi);
    require(ft != rt && ft != usdc && rt != usdc,
        "TRUSTED: the factory makes both legs fresh, apart from each other and the USDC (createCurrency)");
    require(rwaFiat != ft && rwaFiat != rt,
        "TRUSTED: the legs are made after the Curator names rwaFiat, so neither is it (createCurrency)");
    // The rwaFiat stays unpinned apart from the USDC, as the factory leaves that pair unchecked; it stays reachable
    require(ft != _MetaVifi && rt != _MetaVifi && rwaFiat != _MetaVifi && rateSource != _MetaVifi
        && !AYC_VENUE_STAND_IN(ft) && !AYC_VENUE_STAND_IN(rt) && !AYC_VENUE_STAND_IN(rwaFiat)
        && !AYC_VENUE_STAND_IN(rateSource),
        "TRUSTED: the factory deploys the legs, the Curator names rwaFiat and rate source, none core or venue");
    // The key checks of registerCurrency (AirlockLib._checkKeys), out of this scene, assumed as the baseline does.
    require((ghostMvOneCurrencySsammKeyCurrency0 == ft && ghostMvOneCurrencySsammKeyCurrency1 == rwaFiat)
        || (ghostMvOneCurrencySsammKeyCurrency0 == rwaFiat && ghostMvOneCurrencySsammKeyCurrency1 == ft),
        "TRUSTED: registerCurrency's _checkKeys keys the ssAMM pool on the FT and the rwaFiat (AirlockLib._checkKeys)");
    require((ghostMvOneCurrencyVpammKeyCurrency0 == ft && ghostMvOneCurrencyVpammKeyCurrency1 == rt)
        || (ghostMvOneCurrencyVpammKeyCurrency0 == rt && ghostMvOneCurrencyVpammKeyCurrency1 == ft),
        "TRUSTED: registerCurrency's _checkKeys keys the vpAMM pool on the FT and the RT (AirlockLib._checkKeys)");
    require(ghostMvOneCurrencyFtIsCurrency0 == (ghostMvOneCurrencyVpammKeyCurrency0 == ft),
        "TRUSTED: registerCurrency's _checkKeys ties ftIsCurrency0 to the vpAMM key order (AirlockLib._checkKeys)");
    setupOracleGateCvl(rateSource, ghostMvCurrencyIdsElements[0]);
    setupPoolManagerPoolInitialized(pm, ghostMvOneCurrencyVpammKeyCurrency0, ghostMvOneCurrencyVpammKeyCurrency1,
        require_uint24(ghostMvOneCurrencyVpammKeyFee24), require_int24(ghostMvOneCurrencyVpammKeyTickSpacing24),
        ghostMvOneCurrencyVpammKeyHooks);
    setupPoolManagerVpammPool(pm, ghostMvOneCurrencyVpammKeyCurrency0, ghostMvOneCurrencyVpammKeyCurrency1,
        require_uint24(ghostMvOneCurrencyVpammKeyFee24), require_int24(ghostMvOneCurrencyVpammKeyTickSpacing24),
        ghostMvOneCurrencyVpammKeyHooks);
}

// The hook's side of the models: its own ssAMM pool, which the factory initialized when it opened the currency, and
// the hook's tokens and PoolManager apart from the compiled contracts.
function setupMetaVifiLinkedssAMMHookNeighbours() {
    address pm = _MetaVifi.poolManager();
    address usdc = _MetaVifi.usdc();
    require(pm != _ssAMMHook && pm != _HelperCVL,
        "TRUSTED: the deployment wires a PoolManager other than the hook");
    // One key: the factory builds it, initializes the pool with it and registers it (ViFiFactory.createCurrency).
    require(ghostSsPoolKeyCurrencyZero == ghostMvOneCurrencySsammKeyCurrency0
        && ghostSsPoolKeyCurrencyOne == ghostMvOneCurrencySsammKeyCurrency1
        && ghostSsPoolKeyFee24 == ghostMvOneCurrencySsammKeyFee24
        && ghostSsPoolKeyTickSpacing24 == ghostMvOneCurrencySsammKeyTickSpacing24
        && ghostSsPoolKeyHooks == ghostMvOneCurrencySsammKeyHooks,
        "TRUSTED: the factory registers the currency with the key it binds the hook to");
    require(ghostSsPoolKeyCurrencyZero != _ssAMMHook && ghostSsPoolKeyCurrencyZero != pm
        && ghostSsPoolKeyCurrencyZero != _MetaVifi && ghostSsPoolKeyCurrencyZero != _HelperCVL
        && !AYC_VENUE_STAND_IN(ghostSsPoolKeyCurrencyZero)
        && ghostSsPoolKeyCurrencyOne != _ssAMMHook && ghostSsPoolKeyCurrencyOne != pm
        && ghostSsPoolKeyCurrencyOne != _MetaVifi && ghostSsPoolKeyCurrencyOne != _HelperCVL
        && !AYC_VENUE_STAND_IN(ghostSsPoolKeyCurrencyOne),
        "TRUSTED: the factory keys the ssAMM pool on two tokens, none the hook, PoolManager, core or a venue");
    require(usdc != _ssAMMHook && usdc != _HelperCVL
        && ghostMvOneCurrencyFt != _ssAMMHook && ghostMvOneCurrencyFt != _HelperCVL
        && ghostMvOneCurrencyRt != _ssAMMHook && ghostMvOneCurrencyRt != _HelperCVL
        && ghostMvOneCurrencyRwaFiat != _ssAMMHook && ghostMvOneCurrencyRwaFiat != _HelperCVL
        && ghostMvOneCurrencyRateSource != _ssAMMHook && ghostMvOneCurrencyRateSource != _HelperCVL,
        "TRUSTED: the core's tokens and rate source are deployed apart from the hook");
    setupPoolManagerPoolInitialized(pm, ghostSsPoolKeyCurrencyZero, ghostSsPoolKeyCurrencyOne,
        require_uint24(ghostSsPoolKeyFee24), require_int24(ghostSsPoolKeyTickSpacing24), ghostSsPoolKeyHooks);
}

// The hook's swap path and the core's swap doors run inside the swapper's lock; the Guarantor and rent doors may run
// outside one, so the scene setup does not assume it.
function setupMetaVifiLinkedssAMMHookInSwap() {
    setupPoolManagerUnlocked(_MetaVifi.poolManager());
}

// The owner the core's withdrawal request and book closure forward to the hook. Neither hook door decodes a salt, so
// a zero owner would move the locked row. Called at those two doors with their owner argument.
function setupMetaVifiLinkedssAMMHookOwner(address owner) {
    require(owner != 0, "TRUSTED: only the keeper calls these doors, and VifiKeeper names its own caller as the owner");
}

// The pool a swap the PoolManager forwards to this hook trades: the hook never checks the key it is handed, but the
// PoolManager swaps only an initialized pool through the hook its key names, and this hook admitted one key.
function setupMetaVifiLinkedssAMMHookSwapKey(PoolIdLibrary.PoolKey key) {
    require(key.currency0 == ghostSsPoolKeyCurrencyZero && key.currency1 == ghostSsPoolKeyCurrencyOne
        && to_mathint(key.fee) == ghostSsPoolKeyFee24 && to_mathint(key.tickSpacing) == ghostSsPoolKeyTickSpacing24
        && key.hooks == ghostSsPoolKeyHooks,
        "TRUSTED: the PoolManager swaps only an initialized pool, and this hook admits one key at initialize");
}
