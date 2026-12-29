// Entry file for seven variable rules, the pool's ten dead doors out by the conf's filter. Own file: the filter twin.

import "ssAMMHook_variable_transitions.spec";

// The scene's neighbour models, bound at every setup.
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

use rule vtSsLockIsSetOnlyToOneCommitmentPeriodFromNow;
use rule vtSsLockIsSetOnlyByAWithdrawalRequest;
use rule vtSsLockIsClearedOnlyByAPayout;
use rule vtSsBankedRentFallsOnlyWhenSettled;
use rule vtSsPoolManagerDeltaMovesOnlyInTheSwapCallback;
use rule vtSsOnlyASweepOrASwapMovesTheFirstCurrencyExcessClaims;
use rule vtSsOnlyASweepOrASwapMovesTheSecondCurrencyExcessClaims;
