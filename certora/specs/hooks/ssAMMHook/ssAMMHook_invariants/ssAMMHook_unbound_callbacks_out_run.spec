// Entry file for eleven unbound-lane rules, the pool's eight dead doors out by the conf's filter. Own file: the filter twin.

import "ssAMMHook_unbound.spec";

// The scene's neighbour models, bound at every setup.
override function setupssAMMHookModels() {
    setupssAMMHookNeighbours();
}

// SCOPE: the binding state is free, so a hook before initialize, before bindCurrency and bound all start here
override function setupssAMMHookBindMode() {
}

// The hook refuses every call of these eight functions, bound or not; the README of the hook's invariants names the
// specs that show it.
// TRUSTED: conf cuts afterInitialize from every property
// TRUSTED: conf cuts beforeRemoveLiquidity from every property
// TRUSTED: conf cuts afterRemoveLiquidity, afterSwap from each property
// TRUSTED: conf cuts beforeAddLiquidity, afterDonate from each property
// TRUSTED: conf cuts afterAddLiquidity, beforeDonate from each property
use invariant currencyZeroScaleMatchesItsDecimals;
use invariant currencyOneScaleMatchesItsDecimals;
use invariant boundCoreHasARecordedInitializer;
use invariant unboundHookHoldsNoSharesNoPendingSharesNoRentDebtAndNoPendingRent;
use rule vtSsFirstScaleIsWrittenOnlyWhileThePoolIsUnset;
use rule vtSsSecondScaleIsWrittenOnlyWhileThePoolIsUnset;
use rule vtSsInitializerIsWrittenOnlyWhileThePoolIsUnset;
use rule vtSsCoreIsWrittenOnlyWhileUnbound;
use rule vtSsCurrencyIdIsWrittenOnlyWhileUnbound;
use rule acSsOnlyThePoolsOpenerBindsTheCore;
use rule acSsOnlyThePoolManagerOpensThePool;
