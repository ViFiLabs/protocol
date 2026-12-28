// Entry file for fourteen hook invariants, the pool's ten dead doors out by the conf's filter. Own file: the filter twin.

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
// TRUSTED: conf cuts beforeInitialize from every property
// TRUSTED: conf cuts bindCurrency from every property

use invariant activeSharesSumToTheTotal;
use invariant pendingSharesSumToTheTotal;
use invariant lockedRowIsHeldExactlyWhileThePoolHasShares;
use invariant poolWithoutSharesHasNoPendingShares;
use invariant poolWithoutSharesHoldsNoCurrencyZero;
use invariant poolWithoutSharesHoldsNoCurrencyOne;
use invariant currencyZeroReserveIsBackedByTheHooksClaims;
use invariant currencyOneReserveIsBackedByTheHooksClaims;
use invariant pendingSharesCarryALock;
use invariant currencyZeroScaleMatchesItsDecimals;
use invariant currencyOneScaleMatchesItsDecimals;
use invariant boundCoreHasARecordedInitializer;
use invariant poolWithSharesHoldsSomeCurrencyZero;
use invariant poolWithSharesHoldsSomeCurrencyOne;
