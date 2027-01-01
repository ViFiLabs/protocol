import "../../../shared/env.spec";
import "../../../shared/tokens/erc20.spec";
import "../../../shared/tokens/safe_erc20.spec";
import "../../../shared/tokens/SplitLeg_cvl.spec";
import "../../../shared/tokens/erc6909.spec";
import "../../../shared/tokens/currency_library.spec";
import "../../../shared/bitops.spec";
import "../../../shared/math.spec";
import "../../../shared/libraries/ssAMMMath.spec";
import "ssAMMHook_storage.spec";

using HelperCVL as _HelperCVL;

// Declared by the hook's model too, so the model and this floor cannot meet in one scene.
persistent ghost bool ghostSsModeMarker;

methods {
    function _HelperCVL.amount0(HelperCVL.BalanceDelta) external returns (int128) envfree;
    function _HelperCVL.amount1(HelperCVL.BalanceDelta) external returns (int128) envfree;
    function _HelperCVL.getSpecifiedDelta(HelperCVL.BeforeSwapDelta) external returns (int128) envfree;
    function _HelperCVL.getUnspecifiedDelta(HelperCVL.BeforeSwapDelta) external returns (int128) envfree;
    function _HelperCVL.unwrapCurrency(HelperCVL.Currency) external returns (address) envfree;
    function ssAMMHookHarness.amplification() external returns (uint64) envfree;
    function ssAMMHookHarness.metaVifi() external returns (address) envfree;

    // SAFE: a hook proxy runs initialize inside its own constructor, the initializer modifier refuses every later
    // call, and the factory admits only proxies of its beacon. The harness constructor writes what initialize writes.
    function ssAMMHookHarness.initialize(bytes) external => NONDET DELETE;
}

definition EXCLUDED_FUNCTION_SS(method f) returns bool =
    f.isView || f.isPure || f.isFallback
    ;

// Boundaries / domain constants

// SAFE: retyped SSAMM_MINIMUM_LIQUIDITY and SSAMM_MIN_COMMITMENT_LOCK (1 days) of ssAMMHook.sol, which expose no getter
definition MINIMUM_LIQUIDITY_SS_CVL() returns mathint = 1000;
definition MIN_COMMITMENT_LOCK_SS_CVL() returns mathint = 86400;

// SAFE: retyped internal MAX_RESERVE_CORRECTION of ssAMMHook.sol, no getter; _solveReserve tries 3 + 1 candidates
definition MAX_RESERVE_CORRECTION_SS_CVL() returns mathint = 3;

// SAFE: retyped internal MAX_SWAP_AMOUNT (type(int128).max) and USDC_TO_WAD of ssAMMHook.sol, which expose no getter.
definition MAX_SWAP_AMOUNT_SS_CVL() returns mathint = 170141183460469231731687303715884105727;
definition USDC_TO_WAD_SS_CVL() returns mathint = 10^12;

// SAFE: retyped 1e18 of ssAMMHook.sol, the unit of the rent index and the WAD reserves; a frozen scale is at most this
definition WAD_SS_CVL() returns mathint = 10^18;
definition MAX_WAD_SCALE_SS_CVL() returns mathint = 10^18;

// SAFE: retyped internal MAX_SSAMM_A of ViFiFactory.sol, no getter: the factory admits an amplification below this
definition MAX_SSAMM_A_SS_CVL() returns mathint = 1000000;

// SAFE: restates wadScale of ssAMMHook.sol: a leg of `decimals` (at most 18) freezes the scale 10^(18 - decimals) (S06)
definition SS_WAD_SCALE_OF(mathint decimals, mathint scale) returns bool =
    (decimals == 18 && scale == 1) || (decimals == 17 && scale == 10) || (decimals == 16 && scale == 10^2)
    || (decimals == 15 && scale == 10^3) || (decimals == 14 && scale == 10^4) || (decimals == 13 && scale == 10^5)
    || (decimals == 12 && scale == 10^6) || (decimals == 11 && scale == 10^7) || (decimals == 10 && scale == 10^8)
    || (decimals == 9 && scale == 10^9) || (decimals == 8 && scale == 10^10) || (decimals == 7 && scale == 10^11)
    || (decimals == 6 && scale == 10^12) || (decimals == 5 && scale == 10^13) || (decimals == 4 && scale == 10^14)
    || (decimals == 3 && scale == 10^15) || (decimals == 2 && scale == 10^16) || (decimals == 1 && scale == 10^17)
    || (decimals == 0 && scale == 10^18);

function setupBoundariesssAMMHook() {
}

// The neighbour models' setup: none here; a spec that imports a neighbour layer overrides this with that layer's.
function setupssAMMHookModels() {
}

// The binding state the scene starts from: the hook as the factory leaves it, pool initialized and currency bound.
// The unbound lane overrides this to start before either binding.
function setupssAMMHookBindMode() {
    require(ghostSsPoolKeyHooks != 0, "TRUSTED: the pool key is bound from initialize");
    require(ghostSsWadScaleZero64 != 0, "TRUSTED: the first leg's scale is frozen from initialize");
    require(ghostSsWadScaleOne64 != 0, "TRUSTED: the second leg's scale is frozen from initialize");
    require(ghostSsCurrencyId != to_bytes32(0), "TRUSTED: the factory binds the currency id from initialize");
}

function setupssAMMHook(env e) {
    setupEnv(e);
    setupBoundariesssAMMHook();
    setupERC20();
    setupERC6909();
    setupssAMMHookBindMode();
    require(ghostSsCore == _ssAMMHook.metaVifi(), "SAFE: the ghost names the core the logic was built with");
    require(ghostSsCore != 0, "TRUSTED: the logic is deployed against the core, a contract its constructor calls");
    require(to_mathint(_ssAMMHook.amplification()) < MAX_SSAMM_A_SS_CVL(),
        "UNSAFE: amplification below MAX_SSAMM_A; the factory checks a proxy's value only when it admits it");
    setupssAMMHookModels();
}
