// The core as its Solidity stub and the PoolManager as a model, for the solo scene.

import "VARQHook_base.spec";
import "../../../shared/models/PoolManager_cvl.spec";
import "../../../shared/models/PoolManager_removal_tie_none.spec";

using VARQCoreStub as _VARQCoreStub;

methods {
    function _VARQHook.usdc() external returns (address) envfree;
    function _VARQHook.poolManager() external returns (address) envfree;
    function _VARQCoreStub.factory() external returns (address) envfree;
    function _VARQCoreStub.usdc() external returns (address) envfree;
    function _VARQCoreStub.ft() external returns (address) envfree;
    function _VARQCoreStub.poolManager() external returns (address) envfree;

    // SAFE: the stub calls back its own caller, and the hook is the one contract of the scene that answers it
    function _.varqCallback(bytes32, address, uint256, bytes) external => DISPATCHER(true) UNRESOLVED;
}

// Binds the stub to the currency the hook's key trades.
function setupVARQCoreStub() {
    address hookUsdc = _VARQHook.usdc();
    address keyFt = ghostVaBoundKeyCurrencyZero == hookUsdc ? ghostVaBoundKeyCurrencyOne : ghostVaBoundKeyCurrencyZero;
    address boundFt = _VARQCoreStub.ft();
    require(_VARQCoreStub.factory() != 0,
        "TRUSTED: governance binds the core's factory once, never to zero (MetaVifi.setFactory)");
    require(_VARQCoreStub.usdc() == hookUsdc,
        "TRUSTED: the factory admits only its VARQ beacon's proxies, whose logic reads USDC from the factory's core");
    require(_VARQCoreStub.poolManager() == _VARQHook.poolManager(),
        "TRUSTED: the factory opens the VARQ pool on the core's own PoolManager (ViFiFactory: meta_.poolManager())");
    require((ghostVaBoundKeyHooks == 0 || boundFt == keyFt) && boundFt != hookUsdc,
        "TRUSTED: the factory pairs the core's USDC with the currency's FT on the VARQ key (ViFiFactory._openVARQ)");
    setupSplitLeg(boundFt, _VARQCoreStub);
    require(ghostSplitLegMetaVifi[hookUsdc] == _VARQCoreStub,
        "SCOPE: the stub issues the USDC a contraction pays, for the core's own payout; nothing else here mints USDC");
}

function setupVARQHookNeighbours() {
    address pm = _VARQHook.poolManager();
    address hookUsdc = _VARQHook.usdc();
    address boundFt = _VARQCoreStub.ft();
    require(pm != _VARQHook && pm != _VARQCoreStub && pm != _HelperCVL,
        "TRUSTED: the deployment wires a PoolManager other than the hook and the core");
    require(hookUsdc != _VARQHook && hookUsdc != _VARQCoreStub && hookUsdc != pm && hookUsdc != _HelperCVL
        && boundFt != _VARQHook && boundFt != _VARQCoreStub && boundFt != pm && boundFt != _HelperCVL,
        "TRUSTED: the key's legs are tokens, neither the hook, the core nor the PoolManager");
    setupVARQCoreStub();
    setupPoolManager(pm);
}

// The swap path runs inside the swapper's lock; bind and initialize may run outside one, so the scene setup does not
// assume it.
function setupVARQHookInSwap() {
    setupPoolManagerUnlocked(_VARQHook.poolManager());
}

// A parametric varqCallback sent by the stub outside any swap: the real core calls back only the hook that called
// its swap door, inside that hook's beforeSwap. A rule over the refusal of a foreign sender does not call this.
function requireVARQHookCallbackInSwap(env e, method f) {
    require(f.selector != sig:_VARQHook.varqCallback(bytes32, address, uint256, bytes).selector
        || e.msg.sender != _VARQCoreStub,
        "SAFE: the core calls varqCallback back only inside the swap door the hook itself called");
}
