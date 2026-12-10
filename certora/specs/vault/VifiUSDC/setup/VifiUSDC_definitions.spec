// The helper functions of the VifiUSDC valid state spec, which imports this file.

function requireVifiUSDCInvariants(env e) {
    require(ghostERC20TotalSupply256[_VifiUSDC] == ghostVuShareBalanceTotal,
        "TRUSTED: OpenZeppelin ERC20 keeps the share supply equal to the sum of share balances, outside the audit");
    requireInvariant escrowCoversEveryUnpricedRequest(e);
    requireInvariant vaultNamesNoOperator(e);
    requireInvariant vaultGrantsNoShareAllowance(e);
    requireInvariant batchIsTheSumOfRequests(e);
    requireInvariant controllerClaimsAtMostItsRequest(e);
    requireInvariant epochClaimTotalIsTheSumOfClaims(e);
    requireInvariant epochClaimTotalAtMostTheBatch(e);
    requireInvariant outstandingObligationIsWhatOpenEpochsOwe(e);
    requireInvariant epochDeliversAtMostItsFunding(e);
    requireInvariant epochFundingAtMostItsObligation(e);
    requireInvariant unpricedEpochOwesNothing(e);
    requireInvariant unpricedEpochIsUnfunded(e);
    requireInvariant unpricedEpochDeliveredNothing(e);
    requireInvariant unpricedEpochHasNoClaims(e);
    requireInvariant settlementEpochNotPastTheOpenEpoch(e);
    requireInvariant everyEpochBeforeSettlementIsPriced(e);
    requireInvariant pricedEpochIsBeforeTheOpenEpoch(e);
    requireInvariant pricedEpochIsNotPastSettlement(e);
    requireInvariant pricedSettlementEpochStillHasSharesToClaim(e);
    requireInvariant unopenedEpochHasNoCutoff(e);
    requireInvariant entryFeeWithinCap(e);
    requireInvariant exitFeeWithinCap(e);
    requireInvariant managementFeeWithinCap(e);
    requireInvariant performanceFeeWithinCap(e);
    requireInvariant cooldownAtLeastMinimum(e);
    requireInvariant cooldownAtMostEpochLength(e);
    requireInvariant epochLengthAtLeastMinimum(e);
    requireInvariant epochLengthAtMostMaximum(e);
    requireInvariant eligibilityNotBeforeCutoff(e);
    requireInvariant cutoffsStrictlyIncrease(e);
    requireInvariant controllerEpochListAscends(e);
    requireInvariant queuedEpochIsListed(e);
    requireInvariant listedEpochIsQueued(e);
    requireInvariant claimHeadWithinList(e);
    requireInvariant listedEpochNotPastTheOpenEpoch(e);
    requireInvariant feeRemainderBelowOneUsdcUnit(e);
    requireInvariant epochIndexAtLeastOne(e);
    requireInvariant settlementEpochAtLeastOne(e);
    requireInvariant queuedEpochHasABatch(e);
    requireInvariant usdcImmutablesAgree();
    requireInvariant coreIsNonzero();
    requireInvariant assetIsNonzero();
    requireInvariant governanceIsNonzero();
    require((forall uint64 ep. forall address c.
        ghostVuUnclaimed[ep][c] == (ghostVuRequested256[ep][c] > ghostVuClaimed256[ep][c]
            ? ghostVuRequested256[ep][c] - ghostVuClaimed256[ep][c] : 0)),
        "SAFE: binds unclaimed to request less claim, as the hooks do");
    requireInvariant epochRemainderIsTheSumOfUnclaimed(e);
    requireInvariant epochDeliversAtMostItsClaimsWorth(e);
    require((forall uint64 ep. ghostVuReservationTerm[ep] == VU_OPEN_RESERVATION_TERM(ep)),
        "SAFE: binds each term to the clamped open reservation");
}

function setupVifiUSDCValidState(env e) {
    setupVifiUSDC(e);
    requireVifiUSDCInvariants(e);
}

function SETUP_VU(env e, env eFunc) {
    requireSameEnv(e, eFunc);
    setupVifiUSDC(e);
    requireInvariant usdcImmutablesAgree();
    requireInvariant coreIsNonzero();
    requireInvariant assetIsNonzero();
    requireInvariant governanceIsNonzero();
}

function SETUP_FULL_VU(env e, env eFunc) {
    requireSameEnv(e, eFunc);
    setupVifiUSDC(e);
    requireVifiUSDCInvariants(e);
}

// The claiming controller's pro rata entitlement fits what is left of each epoch's funding.
definition VU_CLAIMER_ENTITLEMENT_FITS_THE_FUNDING_LEFT(address c) returns bool =
    forall uint64 ep. ghostVuEpochDelivered256[ep] * ghostVuEpochSharesRequested256[ep]
        + ghostVuRequested256[ep][c] * ghostVuEpochPaid256[ep]
        <= ghostVuEpochSharesRequested256[ep] * ghostVuEpochPaid256[ep]
        + ghostVuClaimed256[ep][c] * ghostVuEpochObligation256[ep];
