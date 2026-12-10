// The PoolManager can carry a fixed-input swap whose solved reserve needs the final correction. Own file: by topic only.

import "../ssAMMHook_invariants/ssAMMHook_valid_state.spec";
import "../setup/ssAMMHook_solo.spec";
import "../setup/ssAMMHook_reachability_definitions.spec";

// The scene's neighbour models, bound at every setup.
override function setupssAMMHookModels() {
    setupssAMMHookNeighbours();
}

// SS-RC-18: the PoolManager can carry a fixed-input swap whose solved reserve needs the final correction.
// NOTE: d and y are free monotone summaries; the three short answers are the model's, unshown for the real curve.
rule rcSsThePoolManagerCanCarryAnExactInputSwapOnTheLastCorrection(env e, address sender,
    PoolIdLibrary.PoolKey key, Hooks.SwapParams params, bytes hookData)
{
    setupssAMMHookValidState(e);
    requireSsSwapOnTheBoundPool(key.currency0, key.currency1, key.fee, key.tickSpacing, key.hooks);
    setupssAMMHookInSwap();
    require(ghostSsWadScaleZero64 == 1 && ghostSsWadScaleOne64 == 1,
        "SCOPE: two 18-decimal legs, where each reserve is its own WAD value");

    mathint inBefore = params.zeroForOne ? ghostSsReserveZero128 : ghostSsReserveOne128;
    mathint outBefore = params.zeroForOne ? ghostSsReserveOne128 : ghostSsReserveZero128;
    uint256 a = _ssAMMHook.amplification();
    uint256 dBefore = ghostSsAMMMathD(require_uint256(inBefore), require_uint256(outBefore), a);
    uint256 known = require_uint256(inBefore - params.amountSpecified);
    mathint first = ghostSsAMMMathY(known, dBefore, a);
    require(ghostSsAMMMathD(known, require_uint256(first), a) < dBefore
        && ghostSsAMMMathD(known, require_uint256(first + 1), a) < dBefore
        && ghostSsAMMMathD(known, require_uint256(first + 2), a) < dBefore,
        "SCOPE: the curve's answer and the next two candidates fall short of the invariant");

    _ssAMMHook.beforeSwap(e, sender, key, params, hookData);

    mathint inAfter = params.zeroForOne ? ghostSsReserveZero128 : ghostSsReserveOne128;
    mathint outAfter = params.zeroForOne ? ghostSsReserveOne128 : ghostSsReserveZero128;
    satisfy(params.amountSpecified < 0 && inAfter > inBefore && outAfter < outBefore,
        "a trade sized by its input moves both reserves");
}
