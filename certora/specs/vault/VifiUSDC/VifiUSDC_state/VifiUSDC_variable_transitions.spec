// What never moves back or changes alone: the fee mark, priced epochs, cursors, reserves, fees and obligations. Own file: by topic only.

import "VifiUSDC_valid_state.spec";
import "../setup/core/VifiUSDC_solo.spec";

// The scene's neighbour models, bound at every setup.
override function setupVifiUSDCModels() {
    setupVifiUSDCNeighbours();
}

// The keeper's mark moves the core's marks, which the core model redraws.
override function onMarkVifiKeeperCVL(env e) {
    mvMarkYieldEffectCVL();
}

// VU-VT-01: the high water mark the performance fee is charged against is never lowered.
rule vtVuHighWaterMarkNeverDecreases(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } {
    env eFunc;
    SETUP_VU(e, eFunc);

    mathint markBefore = ghostVuHighWaterMark256;

    f(eFunc, args);

    assert(ghostVuHighWaterMark256 >= markBefore, "the vault never lowers its high water mark");
}

// VU-VT-02: once an epoch is priced it stays priced.
rule vtVuPricedEpochStaysPriced(env e, method f, calldataarg args, uint64 ep)
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } {
    env eFunc;
    SETUP_VU(e, eFunc);

    bool pricedBefore = ghostVuEpochFulfilled[ep];

    f(eFunc, args);

    assert(pricedBefore => ghostVuEpochFulfilled[ep], "a priced epoch is never unpriced");
}

// VU-VT-03: ⭐ a priced epoch's share price never changes.
rule vtVuPricedEpochKeepsItsPrice(env e, method f, calldataarg args, uint64 ep)
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } {
    env eFunc;
    SETUP_VU(e, eFunc);

    bool pricedBefore = ghostVuEpochFulfilled[ep];
    mathint priceBefore = ghostVuEpochPE256[ep];

    f(eFunc, args);

    assert(pricedBefore => ghostVuEpochPE256[ep] == priceBefore, "a priced epoch keeps the price it was struck at");
}

// VU-VT-04: a priced epoch's obligation never changes.
rule vtVuPricedEpochKeepsItsObligation(env e, method f, calldataarg args, uint64 ep)
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } {
    env eFunc;
    SETUP_VU(e, eFunc);

    bool pricedBefore = ghostVuEpochFulfilled[ep];
    mathint obligationBefore = ghostVuEpochObligation256[ep];

    f(eFunc, args);

    assert(pricedBefore => ghostVuEpochObligation256[ep] == obligationBefore,
        "a priced epoch keeps the obligation it was set");
}

// VU-VT-05: the epoch open for requests moves forward by at most one epoch in a call.
rule vtVuOpenEpochStepsByAtMostOne(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } {
    env eFunc;
    SETUP_VU(e, eFunc);

    mathint openBefore = ghostVuEpochIndex64;

    f(eFunc, args);

    assert(ghostVuEpochIndex64 == openBefore || ghostVuEpochIndex64 == openBefore + 1,
        "a call opens at most the next epoch");
}

// VU-VT-06: the settlement epoch never moves back.
rule vtVuSettlementEpochNeverMovesBack(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } {
    env eFunc;
    SETUP_VU(e, eFunc);

    mathint settlementBefore = ghostVuSettlementEpoch64;

    f(eFunc, args);

    assert(ghostVuSettlementEpoch64 >= settlementBefore, "settlement never returns to an earlier epoch");
}

// VU-VT-07: the settlement epoch moves forward by at most one epoch in a call.
rule vtVuSettlementEpochStepsByAtMostOne(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } {
    env eFunc;
    SETUP_VU(e, eFunc);
    requireInvariant pricedEpochIsNotPastSettlement(e);

    mathint settlementBefore = ghostVuSettlementEpoch64;

    f(eFunc, args);

    assert(ghostVuSettlementEpoch64 <= settlementBefore + 1, "a call settles at most one epoch");
}

// VU-VT-08: a user's claim position never moves back.
rule vtVuClaimCursorNeverMovesBack(env e, method f, calldataarg args, address c)
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } {
    env eFunc;
    SETUP_VU(e, eFunc);

    mathint headBefore = ghostVuClaimHead256[c];

    f(eFunc, args);

    assert(ghostVuClaimHead256[c] >= headBefore, "a controller's claim cursor only moves forward");
}

// VU-VT-09: what the protocol has reserved for an epoch never decreases.
rule vtVuEpochFundingNeverDecreases(env e, method f, calldataarg args, uint64 ep)
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } {
    env eFunc;
    SETUP_VU(e, eFunc);

    mathint fundedBefore = ghostVuEpochPaid256[ep];

    f(eFunc, args);

    assert(ghostVuEpochPaid256[ep] >= fundedBefore, "an epoch's reserved funding is never taken back");
}

// VU-VT-10: the time of the last fee accrual never moves back while chain time moves forward.
rule vtVuFeeAccrualTimeNeverMovesBack(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } {
    env eFunc;
    SETUP_VU(e, eFunc);
    require(ghostVuLastFeeAccrual64 <= to_mathint(e.block.timestamp),
        "SAFE: the stamp is an earlier block's time, and chain time never moves back");

    mathint accrualBefore = ghostVuLastFeeAccrual64;

    f(eFunc, args);

    assert(ghostVuLastFeeAccrual64 >= accrualBefore, "fees are never accrued from an earlier time again");
}

// VU-VT-11: the manager's fees, queued in the vault or credited in the protocol, never shrink.
rule vtVuManagerFeesQueuedOrBookedNeverShrink(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } {
    env eFunc;
    SETUP_VU(e, eFunc);

    mathint feesBefore = ghostVuPendingFees256 + ghostMvCvlTU256;

    f(eFunc, args);

    assert(ghostVuPendingFees256 + ghostMvCvlTU256 >= feesBefore,
        "a queued fee leaves the queue only into the core's fee purse");
}

// VU-VT-12: outside an upgrade, the queued manager fees rise only by a deposit, mint, epoch pricing or fee change.
rule vtVuQueuedFeesRiseOnlyThroughAChargingCall(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } {
    env eFunc;
    SETUP_VU(e, eFunc);

    mathint queuedBefore = ghostVuPendingFees256;

    f(eFunc, args);

    assert(ghostVuPendingFees256 > queuedBefore =>
        f.selector == sig:deposit(uint256, address).selector || f.selector == sig:mint(uint256, address).selector
        || f.selector == sig:fulfillEpoch().selector
        || f.selector == sig:setFees(uint16, uint16, uint16, uint16).selector,
        "only a call that charges a fee queues one");
}

// VU-VT-13: outside an upgrade, the vault's outstanding obligation rises only when an epoch is priced.
rule vtVuOutstandingObligationRisesOnlyThroughFulfilment(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } {
    env eFunc;
    SETUP_VU(e, eFunc);

    mathint owedBefore = ghostVuOutstandingObligation256;

    f(eFunc, args);

    assert(ghostVuOutstandingObligation256 > owedBefore => f.selector == sig:fulfillEpoch().selector,
        "only pricing an epoch adds to what the vault owes");
}

// VU-VT-14: outside an upgrade, no call of the vault changes the USDC it holds.
rule vtVuNoCallChangesTheVaultsUsdcBalance(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } {
    env eFunc;
    SETUP_VU(e, eFunc);

    address usdc = _VifiUSDC.asset();
    mathint heldBefore = ghostERC20Balances128[usdc][_VifiUSDC];

    uint256 amount; address receiver; address controller;
    if (f.selector == sig:redeem(uint256,address,address).selector) {
        require(receiver != _VifiUSDC, "SAFE: a claim to the vault itself reverts in _deliver");
        _VifiUSDC.redeem(eFunc, amount, receiver, controller);
    } else if (f.selector == sig:withdraw(uint256,address,address).selector) {
        require(receiver != _VifiUSDC, "SAFE: a claim to the vault itself reverts in _deliver");
        _VifiUSDC.withdraw(eFunc, amount, receiver, controller);
    } else {
        f(eFunc, args);
    }

    assert(ghostERC20Balances128[usdc][_VifiUSDC] == heldBefore, "the vault ends the call holding the USDC it held");
}

// VU-VT-15: an opened epoch keeps the cutoff it opened with, whatever retiming follows.
rule vtVuOpenedEpochKeepsItsCutoff(env e, method f, calldataarg args, uint64 ep)
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } {
    env eFunc;
    SETUP_VU(e, eFunc);
    requireInvariant unopenedEpochHasNoCutoff(e);

    mathint cutoffBefore = ghostVuEpochCutoffTime64[ep];

    f(eFunc, args);

    assert(cutoffBefore != 0 => ghostVuEpochCutoffTime64[ep] == cutoffBefore,
        "a requester's cutoff never moves once its epoch is open");
}

// VU-VT-16: an opened epoch keeps its earliest fulfilment time, whatever retiming follows.
rule vtVuOpenedEpochKeepsItsEligibility(env e, method f, calldataarg args, uint64 ep)
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } {
    env eFunc;
    SETUP_VU(e, eFunc);
    requireInvariant unopenedEpochHasNoCutoff(e);

    mathint cutoffBefore = ghostVuEpochCutoffTime64[ep];
    mathint eligibleBefore = ghostVuEpochEligibleTime64[ep];

    f(eFunc, args);

    assert(cutoffBefore != 0 => ghostVuEpochEligibleTime64[ep] == eligibleBefore,
        "an open epoch's earliest pricing time never moves");
}

// VU-VT-17: outside an upgrade, no call adds funding to any epoch but the settlement epoch it started with.
// NOTE: The epoch after the settlement epoch is unpriced at the call, by the scene's invariant that none past it is.
rule vtVuOnlyTheSettlementEpochIsFunded(env e, method f, calldataarg args, uint64 ep)
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } {
    env eFunc;
    SETUP_VU(e, eFunc);
    requireInvariant pricedEpochIsNotPastSettlement(e);

    mathint settlementBefore = ghostVuSettlementEpoch64;
    mathint fundedBefore = ghostVuEpochPaid256[ep];

    f(eFunc, args);

    assert(ghostVuEpochPaid256[ep] > fundedBefore => to_mathint(ep) == settlementBefore,
        "only the settlement epoch, as it stood before the call, gains funding");
}

// VU-VT-18: at zero fee rates, each epoch's kept exit rate included, the manager's fees never grow.
// NOTE: The rates are all zero only before the vault's first setFees, which refuses an entry or exit fee under 25 bps.
rule vtVuNoManagerFeeGrowsWhileEveryRateIsZero(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } {
    env eFunc;
    SETUP_VU(e, eFunc);

    bool ratesZero = ghostVuEntryFeeBps16 == 0 && ghostVuExitFeeBps16 == 0 && ghostVuMgmtFeeBps16 == 0
        && ghostVuPerfFeeBps16 == 0 && (forall uint64 ep. ghostVuEpochExitFeeBps16[ep] == 0);
    mathint feesBefore = ghostVuPendingFees256 + ghostMvCvlTU256;

    f(eFunc, args);

    mathint feesAfter = ghostVuPendingFees256 + ghostMvCvlTU256;

    assert(ratesZero => feesAfter <= feesBefore, "no fee is charged while every fee rate is zero");
}

// VU-ST-16: outside an upgrade, no call pays USDC out of two epochs.
// NOTE: Only the payout is read: a claim may still discharge the passed requests that cannot pay.
rule stVuNoCallPaysOutOfTwoEpochs(env e, method f, calldataarg args, uint64 epA, uint64 epB)
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } {
    env eFunc;
    SETUP_VU(e, eFunc);

    mathint paidOutA = ghostVuEpochDelivered256[epA];
    mathint paidOutB = ghostVuEpochDelivered256[epB];

    f(eFunc, args);

    assert(epA != epB => ghostVuEpochDelivered256[epA] == paidOutA || ghostVuEpochDelivered256[epB] == paidOutB,
        "a single call's payout comes out of one epoch's funding");
}
