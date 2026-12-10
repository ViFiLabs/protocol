// Entry file for the ssAMM hook's invariants over the core and PoolManager models. Own file: each run verifies one entry file.

import "ssAMMHook_valid_state.spec";
import "../setup/ssAMMHook_solo.spec";

// The pins on this scene's models; an override binds only in the spec a conf verifies.
override function setupssAMMHookModels() {
    setupssAMMHookNeighbours();
}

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
use invariant hookAmplificationIsPositive;
use invariant poolWithSharesHoldsSomeCurrencyZero;
use invariant poolWithSharesHoldsSomeCurrencyOne;
