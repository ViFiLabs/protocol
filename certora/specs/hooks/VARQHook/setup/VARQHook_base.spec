import "../../../shared/env.spec";
import "../../../shared/tokens/erc20.spec";
import "../../../shared/tokens/safe_erc20.spec";
import "../../../shared/tokens/SplitLeg_cvl.spec";
import "../../../shared/bitops.spec";

using VARQHookHarness as _VARQHook;
using HelperCVL as _HelperCVL;

// Declared by the hook's model too, so the model and this floor cannot meet in one scene.
persistent ghost bool ghostVaModeMarker;

// Declared by the VARQ payer model too: this hook answers varqCallback itself, so that payer never stands in for it.
persistent ghost bool ghostVaPayerModeMarker;

methods {
    function _HelperCVL.getSpecifiedDelta(HelperCVL.BeforeSwapDelta) external returns (int128) envfree;
    function _HelperCVL.getUnspecifiedDelta(HelperCVL.BeforeSwapDelta) external returns (int128) envfree;
    function _HelperCVL.unwrapCurrency(HelperCVL.Currency) external returns (address) envfree;

    // SAFE: a hook proxy runs initialize inside its own constructor, the initializer modifier refuses every later
    // call, and the factory admits only proxies of its beacon. For this hook initialize writes nothing but that latch.
    function VARQHookHarness.initialize(bytes) external => NONDET DELETE;
}

definition EXCLUDED_FUNCTION_VA(method f) returns bool =
    f.isView || f.isPure || f.isFallback
    ;

// Boundaries / domain constants
function setupBoundariesVARQHook() {
}

// The neighbour models' setup: none here; a spec that imports a neighbour layer overrides this with that layer's.
function setupVARQHookModels() {
}

// The binding state the scene starts from: the hook as the factory leaves it, key and id bound. The unbound lane
// overrides this to start before either binding.
function setupVARQHookBindMode() {
    require(ghostVaBoundKeyHooks != 0, "TRUSTED: the pool key is bound from initialize");
    require(ghostVaCurrencyId != to_bytes32(0), "TRUSTED: the factory binds the currency id from initialize");
}

function setupVARQHook(env e) {
    setupEnv(e);
    setupBoundariesVARQHook();
    setupERC20();
    setupVARQHookBindMode();
    require(e.msg.value == 0, "SCOPE: no function of this scene is payable");
    setupVARQHookModels();
}

definition VA_MIN_INT24() returns mathint = -8388608;
definition VA_MAX_INT24() returns mathint = 8388607;

// --- Slot 0: boundKey.currency0 ---

persistent ghost address ghostVaBoundKeyCurrencyZero {
    init_state axiom ghostVaBoundKeyCurrencyZero == 0;
}

hook Sload VARQHookHarness.Currency val _VARQHook.boundKey.currency0 {
    require(ghostVaBoundKeyCurrencyZero == val, "SAFE: binds the read to the first currency of the bound key");
}

hook Sstore _VARQHook.boundKey.currency0 VARQHookHarness.Currency val {
    ghostVaBoundKeyCurrencyZero = val;
}

// --- Slot 1: { boundKey.currency1, boundKey.fee, boundKey.tickSpacing } ---

persistent ghost address ghostVaBoundKeyCurrencyOne {
    init_state axiom ghostVaBoundKeyCurrencyOne == 0;
}

hook Sload VARQHookHarness.Currency val _VARQHook.boundKey.currency1 {
    require(ghostVaBoundKeyCurrencyOne == val, "SAFE: binds the read to the second currency of the bound key");
}

hook Sstore _VARQHook.boundKey.currency1 VARQHookHarness.Currency val {
    ghostVaBoundKeyCurrencyOne = val;
}

// SAFE: the axioms restate the width of the uint24 field this ghost mirrors.
persistent ghost mathint ghostVaBoundKeyFee24 {
    init_state axiom ghostVaBoundKeyFee24 == 0;
    axiom ghostVaBoundKeyFee24 >= 0 && ghostVaBoundKeyFee24 <= max_uint24;
}

hook Sload uint24 val _VARQHook.boundKey.fee {
    require(require_uint24(ghostVaBoundKeyFee24) == val, "SAFE: binds the read to the fee of the bound key");
}

hook Sstore _VARQHook.boundKey.fee uint24 val {
    ghostVaBoundKeyFee24 = val;
}

// SAFE: the axioms restate the width of the int24 field this ghost mirrors.
persistent ghost mathint ghostVaBoundKeyTickSpacing24 {
    init_state axiom ghostVaBoundKeyTickSpacing24 == 0;
    axiom ghostVaBoundKeyTickSpacing24 >= VA_MIN_INT24() && ghostVaBoundKeyTickSpacing24 <= VA_MAX_INT24();
}

hook Sload int24 val _VARQHook.boundKey.tickSpacing {
    require(ghostVaBoundKeyTickSpacing24 == to_mathint(val),
        "SAFE: binds the read to the tick spacing of the bound key");
}

hook Sstore _VARQHook.boundKey.tickSpacing int24 val {
    ghostVaBoundKeyTickSpacing24 = to_mathint(val);
}

// --- Slot 2: boundKey.hooks ---

persistent ghost address ghostVaBoundKeyHooks {
    init_state axiom ghostVaBoundKeyHooks == 0;
}

hook Sload address val _VARQHook.boundKey.hooks {
    require(ghostVaBoundKeyHooks == val, "SAFE: binds the read to the hook the bound key names");
}

hook Sstore _VARQHook.boundKey.hooks address val {
    ghostVaBoundKeyHooks = val;
}

// --- Slot 3: currencyId ---

persistent ghost bytes32 ghostVaCurrencyId {
    init_state axiom ghostVaCurrencyId == to_bytes32(0);
}

hook Sload bytes32 val _VARQHook.currencyId {
    require(ghostVaCurrencyId == val, "SAFE: binds the read to the bound currency id");
}

hook Sstore _VARQHook.currencyId bytes32 val {
    ghostVaCurrencyId = val;
}
