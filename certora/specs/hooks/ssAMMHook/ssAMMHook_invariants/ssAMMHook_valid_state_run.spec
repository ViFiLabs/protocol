// Entry file for the hook's two escrow sums, on the core and PoolManager models. Own file: one entry file per run.

import "ssAMMHook_valid_state.spec";
import "../setup/ssAMMHook_solo.spec";

// The pins on this scene's models; an override binds only in the spec a conf verifies.
override function setupssAMMHookModels() {
    setupssAMMHookNeighbours();
}

// The bound hook refuses every call of these ten functions; the README of the hook's invariants names the specs that
// show it.
// TRUSTED: conf cuts afterInitialize from every property
// TRUSTED: conf cuts beforeRemoveLiquidity from every property
// TRUSTED: conf cuts afterRemoveLiquidity, afterSwap from each property
// TRUSTED: conf cuts beforeAddLiquidity, afterDonate from each property
// TRUSTED: conf cuts afterAddLiquidity, beforeDonate from each property
// TRUSTED: conf cuts beforeInitialize, bindCurrency from each property
use invariant currencyZeroEscrowSumsToTheTotal;
use invariant currencyOneEscrowSumsToTheTotal;
