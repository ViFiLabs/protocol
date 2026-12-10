// Entry file for the vault's invariants, core, keeper and governance as models. Own file: the joint scene must not inherit them.

import "VifiUSDC_valid_state_solo.spec";
import "../setup/core/VifiUSDC_solo.spec";
import "../setup/core/VifiUSDC_valid_state_signer.spec";

// The scene's neighbour models, bound at every setup.
override function setupVifiUSDCModels() {
    setupVifiUSDCNeighbours();
}

// The keeper's mark moves the core's marks, which the core model redraws.
override function onMarkVifiKeeperCVL(env e) {
    mvMarkYieldEffectCVL();
}

use invariant escrowCoversEveryUnpricedRequest;
use invariant vaultNamesNoOperator;
use invariant vaultGrantsNoShareAllowance;
use invariant batchIsTheSumOfRequests;
use invariant controllerClaimsAtMostItsRequest;
use invariant epochClaimTotalIsTheSumOfClaims;
use invariant epochClaimTotalAtMostTheBatch;
use invariant outstandingObligationIsWhatOpenEpochsOwe;
use invariant epochDeliversAtMostItsFunding;
use invariant epochFundingAtMostItsObligation;
use invariant unpricedEpochOwesNothing;
use invariant unpricedEpochIsUnfunded;
use invariant unpricedEpochDeliveredNothing;
use invariant unpricedEpochHasNoClaims;
use invariant settlementEpochNotPastTheOpenEpoch;
use invariant everyEpochBeforeSettlementIsPriced;
use invariant pricedEpochIsBeforeTheOpenEpoch;
use invariant pricedEpochIsNotPastSettlement;
use invariant pricedSettlementEpochStillHasSharesToClaim;
use invariant unopenedEpochHasNoCutoff;
use invariant entryFeeWithinCap;
use invariant exitFeeWithinCap;
use invariant managementFeeWithinCap;
use invariant performanceFeeWithinCap;
use invariant cooldownAtLeastMinimum;
use invariant cooldownAtMostEpochLength;
use invariant epochLengthAtLeastMinimum;
use invariant epochLengthAtMostMaximum;
use invariant eligibilityNotBeforeCutoff;
use invariant cutoffsStrictlyIncrease;
use invariant controllerEpochListAscends;
use invariant queuedEpochIsListed;
use invariant listedEpochIsQueued;
use invariant claimHeadWithinList;
use invariant listedEpochNotPastTheOpenEpoch;
use invariant feeRemainderBelowOneUsdcUnit;
use invariant epochIndexAtLeastOne;
use invariant settlementEpochAtLeastOne;
use invariant queuedEpochHasABatch;
use invariant reservationIsWhatOpenEpochsHoldFunded;
use invariant usdcImmutablesAgree;
use invariant coreIsNonzero;
use invariant assetIsNonzero;
use invariant governanceIsNonzero;
use invariant epochRemainderIsTheSumOfUnclaimed;
use invariant epochDeliversAtMostItsClaimsWorth;
use invariant controllerRequestAtMostTheBatch;
use invariant listedEpochHoldsABatch;
