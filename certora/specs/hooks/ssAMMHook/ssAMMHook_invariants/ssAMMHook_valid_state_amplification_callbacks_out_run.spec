// Entry file for the amplification invariant, the pool's eight dead doors out by the conf's filter. Own file: the filter twin.

import "ssAMMHook_valid_state.spec";
import "../setup/ssAMMHook_solo.spec";

// The pins on this scene's models; an override binds only in the spec a conf verifies.
override function setupssAMMHookModels() {
    setupssAMMHookNeighbours();
}

// The hook refuses every call of these eight functions, bound or not; the README of the hook's invariants names the
// specs that show it.
// TRUSTED: conf cuts afterInitialize from every property
// TRUSTED: conf cuts beforeRemoveLiquidity from every property
// TRUSTED: conf cuts afterRemoveLiquidity, afterSwap from each property
// TRUSTED: conf cuts beforeAddLiquidity, afterDonate from each property
// TRUSTED: conf cuts afterAddLiquidity, beforeDonate from each property
use invariant hookAmplificationIsPositive;
