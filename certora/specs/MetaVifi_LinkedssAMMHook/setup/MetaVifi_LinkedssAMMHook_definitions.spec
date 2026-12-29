// The methods entries, definitions and helper functions of the MetaVifi LinkedssAMMHook valid state spec.

methods {
    function MetaVifiHarness.theta(bytes32) external returns (uint256) envfree;
}

// The scene's parametric doors: the core's eight Guarantor, rent and swap doors and the hook's swap entry.
// SCOPE: the hook's other entries admit only the core or unimplemented callbacks; syncTheta admits only the hook
// SCOPE: the core's two swap doors run in confs of their own, every other door in valid_state.conf
// UNSAFE: no contraction is checked for the rent debt, theta clock and rent book invariants
// UNSAFE: expansion swaps with an OTC desk forward fill are unchecked; no path of this scene runs the fill's booking
definition EXCLUDED_FUNCTION_MS(method f) returns bool =
    f.isView || f.isPure || f.isFallback
    // 0x575e24b4 = beforeSwap(address,(address,address,uint24,int24,address),(bool,int256,uint160),bytes)
    || (f.contract == _ssAMMHook && f.selector != 0x575e24b4)
    || (f.contract == _MetaVifi && f.selector == sig:syncTheta(bytes32).selector);

// The joint invariants every rule of this scene takes; no rule takes the per holder rent debt bound, and only the rules
// that read the clock take the theta clock invariant (theta reverts on some pre states), through the variant below.
function requireMetaVifiLinkedssAMMHookInvariants(env e) {
    requireInvariant coreLeavesTheHookNoFtAllowance(e);
    requireInvariant coreLeavesTheHookNoFiatAllowance(e);
    requireInvariant activeSharesSumToTheTotalWithTheRealCore(e);
    requireInvariant lockedRowHeldExactlyWhileThePoolHasSharesWithTheRealCore(e);
}

function setupMetaVifiLinkedssAMMHookValidState(env e) {
    setupMetaVifiLinkedssAMMHook(e);
    requireMetaVifiLinkedssAMMHookInvariants(e);
}

// The valid state with the theta clock, for the rules that read the clock.
function setupMetaVifiLinkedssAMMHookValidStateWithClock(env e) {
    setupMetaVifiLinkedssAMMHookValidState(e);
    requireInvariant thetaClockReadsTheLiveTheta(e);
}

function SETUP_MS(env e, env eFunc) {
    requireSameEnv(e, eFunc);
    setupMetaVifiLinkedssAMMHook(e);
}

// A withdrawal request or a book closure through the core starts from an account's row, under the proved share sum.
function requireMsOwnerExitStart(env e, address owner) {
    setupMetaVifiLinkedssAMMHookOwner(owner);
    requireInvariant activeSharesSumToTheTotalWithTheRealCore(e);
}
