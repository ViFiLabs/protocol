// What pricing, paying and requesting do to an epoch's shares, obligation and claims, and when epochs open. Own file: by topic only.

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

// VU-ST-01: pricing an epoch burns exactly the epoch's requested shares from the supply.
rule stVuPricingAnEpochBurnsExactlyItsBatch(env e, method f, calldataarg args, uint64 ep)
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } {
    env eFunc;
    SETUP_FULL_VU(e, eFunc);

    bool pricedBefore = ghostVuEpochFulfilled[ep];
    mathint batch = ghostVuEpochSharesRequested256[ep];
    mathint supplyBefore = ghostERC20TotalSupply256[_VifiUSDC];

    f(eFunc, args);

    assert(!pricedBefore && ghostVuEpochFulfilled[ep] => supplyBefore - ghostERC20TotalSupply256[_VifiUSDC] == batch,
        "pricing an epoch burns exactly its batch");
}

// VU-ST-02: pricing an epoch takes its requested shares out of the vault's escrow.
rule stVuPricingAnEpochBurnsItsBatchFromTheEscrow(env e, method f, calldataarg args, uint64 ep)
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } {
    env eFunc;
    SETUP_FULL_VU(e, eFunc);

    bool pricedBefore = ghostVuEpochFulfilled[ep];
    mathint batch = ghostVuEpochSharesRequested256[ep];
    mathint escrowBefore = ghostERC20Balances128[_VifiUSDC][_VifiUSDC];

    f(eFunc, args);

    assert(!pricedBefore && ghostVuEpochFulfilled[ep]
        => escrowBefore - ghostERC20Balances128[_VifiUSDC][_VifiUSDC] == batch,
        "the burned batch comes out of the vault's escrow");
}

// VU-ST-03: pricing an epoch adds exactly the epoch's new obligation to what the vault owes.
rule stVuPricingAnEpochAddsItsObligationToTheOutstanding(env e, method f, calldataarg args, uint64 ep)
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } {
    env eFunc;
    SETUP_FULL_VU(e, eFunc);

    bool pricedBefore = ghostVuEpochFulfilled[ep];
    mathint owedBefore = ghostVuOutstandingObligation256;

    f(eFunc, args);

    assert(!pricedBefore && ghostVuEpochFulfilled[ep]
        => ghostVuOutstandingObligation256 - owedBefore == ghostVuEpochObligation256[ep],
        "a priced epoch's obligation joins what the vault owes");
}

// VU-ST-04: only the settlement epoch is ever priced.
rule stVuOnlyTheSettlementEpochIsPriced(env e, method f, calldataarg args, uint64 ep)
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } {
    env eFunc;
    SETUP_FULL_VU(e, eFunc);

    bool pricedBefore = ghostVuEpochFulfilled[ep];
    mathint settlementBefore = ghostVuSettlementEpoch64;

    f(eFunc, args);

    assert(!pricedBefore && ghostVuEpochFulfilled[ep] => to_mathint(ep) == settlementBefore,
        "epochs are priced in order, the settlement epoch first");
}

// VU-ST-05: no epoch is priced before its earliest fulfilment time.
rule stVuNoEpochIsPricedBeforeItsEligibleTime(env e, method f, calldataarg args, uint64 ep)
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } {
    env eFunc;
    SETUP_FULL_VU(e, eFunc);

    bool pricedBefore = ghostVuEpochFulfilled[ep];
    mathint eligibleBefore = ghostVuEpochEligibleTime64[ep];

    f(eFunc, args);

    assert(!pricedBefore && ghostVuEpochFulfilled[ep] => to_mathint(eFunc.block.timestamp) >= eligibleBefore,
        "an epoch is priced only once its cooldown has run");
}

// VU-ST-06: a newly priced epoch owes its requested shares at its price, rounded down, less the exit fee.
rule stVuPricedObligationIsTheBatchValueLessTheExitFee(env e, method f, calldataarg args, uint64 ep)
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } {
    env eFunc;
    SETUP_FULL_VU(e, eFunc);

    bool pricedBefore = ghostVuEpochFulfilled[ep];
    mathint batch = ghostVuEpochSharesRequested256[ep];
    mathint exitFee = ghostVuExitFeeBps16;

    f(eFunc, args);

    mathint gross = batch * ghostVuEpochPE256[ep] / SHARE_PRICE_TO_USDC_VU_CVL();
    assert(!pricedBefore && ghostVuEpochFulfilled[ep]
        => ghostVuEpochObligation256[ep] == gross - gross * exitFee / BPS_VU_CVL(),
        "an epoch owes its batch at the struck price less the exit fee");
}

// VU-ST-07: a payout from an epoch lowers what the vault owes by at least the USDC it pays.
rule stVuPayoutLowersTheOutstandingByAtLeastWhatItPays(env e, method f, calldataarg args, uint64 ep)
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } {
    env eFunc;
    SETUP_FULL_VU(e, eFunc);

    mathint paidOutBefore = ghostVuEpochDelivered256[ep];
    mathint owedBefore = ghostVuOutstandingObligation256;

    f(eFunc, args);

    mathint paidOut = ghostVuEpochDelivered256[ep] - paidOutBefore;
    assert(paidOut > 0 => owedBefore - ghostVuOutstandingObligation256 >= paidOut,
        "every USDC paid to a claimant comes off what the vault owes");
}

// VU-ST-08: a payout from an epoch always claims shares of that epoch.
rule stVuPayoutClaimsSharesOfItsEpoch(env e, method f, calldataarg args, uint64 ep)
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } {
    env eFunc;
    SETUP_FULL_VU(e, eFunc);

    mathint paidOutBefore = ghostVuEpochDelivered256[ep];
    mathint claimedBefore = ghostVuEpochClaimedShares256[ep];

    f(eFunc, args);

    assert(ghostVuEpochDelivered256[ep] > paidOutBefore => ghostVuEpochClaimedShares256[ep] > claimedBefore,
        "no USDC leaves an epoch without shares claimed against it");
}

// VU-ST-09: a paid claim never takes a user past their pro rata share of what the epoch has been funded.
rule stVuPaidClaimStaysWithinTheControllersProRataShare(env e, method f, calldataarg args, uint64 ep, address c)
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } {
    env eFunc;
    SETUP_FULL_VU(e, eFunc);

    mathint paidOutBefore = ghostVuEpochDelivered256[ep];
    mathint claimedBefore = ghostVuClaimed256[ep][c];

    f(eFunc, args);

    assert(ghostVuEpochDelivered256[ep] > paidOutBefore && ghostVuClaimed256[ep][c] > claimedBefore
        => ghostVuClaimed256[ep][c] * ghostVuEpochObligation256[ep]
            <= ghostVuRequested256[ep][c] * ghostVuEpochPaid256[ep],
        "a claimant is paid only its share of the epoch's funding");
}

// VU-ST-10: a redemption request joins only the epoch open for requests.
rule stVuRequestJoinsOnlyTheOpenEpoch(env e, method f, calldataarg args, uint64 ep, address c)
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } {
    env eFunc;
    SETUP_FULL_VU(e, eFunc);

    mathint requestedBefore = ghostVuRequested256[ep][c];

    f(eFunc, args);

    assert(ghostVuRequested256[ep][c] > requestedBefore => to_mathint(ep) == ghostVuEpochIndex64,
        "a request is filed under the open epoch only");
}

// VU-ST-11: a new request grows its epoch's requested shares by exactly the shares it requests.
rule stVuRequestGrowsTheBatchByTheControllersRequest(env e, method f, calldataarg args, uint64 ep, address c)
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } {
    env eFunc;
    SETUP_FULL_VU(e, eFunc);

    mathint requestedBefore = ghostVuRequested256[ep][c];
    mathint batchBefore = ghostVuEpochSharesRequested256[ep];

    f(eFunc, args);

    mathint added = ghostVuRequested256[ep][c] - requestedBefore;
    assert(added > 0 => ghostVuEpochSharesRequested256[ep] - batchBefore == added,
        "the batch grows by exactly the shares a controller requests");
}

// VU-ST-12: an epoch's requested shares grow only as the vault takes the same shares into escrow.
rule stVuBatchGrowsOnlyAsTheEscrowTakesTheShares(env e, method f, calldataarg args, uint64 ep)
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } {
    env eFunc;
    SETUP_FULL_VU(e, eFunc);

    mathint batchBefore = ghostVuEpochSharesRequested256[ep];
    mathint escrowBefore = ghostERC20Balances128[_VifiUSDC][_VifiUSDC];

    f(eFunc, args);

    mathint added = ghostVuEpochSharesRequested256[ep] - batchBefore;
    assert(added > 0 => ghostERC20Balances128[_VifiUSDC][_VifiUSDC] - escrowBefore == added,
        "every share added to a batch is held in the vault's escrow");
}

// VU-ST-13: an epoch priced owing nothing never holds the next one back.
rule stVuAnEpochPricedOwingNothingReleasesSettlement(env e, method f, calldataarg args, uint64 ep)
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } {
    env eFunc;
    SETUP_FULL_VU(e, eFunc);

    bool pricedBefore = ghostVuEpochFulfilled[ep];

    f(eFunc, args);

    bool pricedAfter = ghostVuEpochFulfilled[ep];
    mathint owedAfter = ghostVuEpochObligation256[ep];
    mathint settlementAfter = ghostVuSettlementEpoch64;

    assert(!pricedBefore && pricedAfter && owedAfter == 0 => settlementAfter > to_mathint(ep),
        "an epoch owing nothing is whole at pricing, and settlement moves on");
}

// VU-ST-14: an epoch opens eligible one cooldown after its cutoff, at the cooldown in force when it opens.
rule stVuAnOpenedEpochIsEligibleACooldownAfterItsCutoff(env e, method f, calldataarg args, uint64 ep)
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } {
    env eFunc;
    SETUP_FULL_VU(e, eFunc);

    mathint cutoffBefore = ghostVuEpochCutoffTime64[ep];
    mathint cooldownBefore = ghostVuCooldown64;

    f(eFunc, args);

    mathint cutoffAfter = ghostVuEpochCutoffTime64[ep];
    mathint eligibleAfter = ghostVuEpochEligibleTime64[ep];

    assert(cutoffBefore == 0 && cutoffAfter != 0 => eligibleAfter == cutoffAfter + cooldownBefore,
        "a new epoch's eligible time is its cutoff plus the prior cooldown");
}

// VU-ST-15: an epoch opens with its cutoff a whole number of epoch lengths after the cutoff before it.
rule stVuANewCutoffLiesWholeEpochLengthsAfterTheLast(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } {
    env eFunc;
    SETUP_FULL_VU(e, eFunc);

    uint64 open = require_uint64(ghostVuEpochIndex64);
    uint64 next = require_uint64(open + 1);
    mathint lastCutoff = ghostVuEpochCutoffTime64[open];
    mathint lengthBefore = ghostVuEpochLength64;

    f(eFunc, args);

    mathint openAfter = ghostVuEpochIndex64;
    mathint newCutoff = ghostVuEpochCutoffTime64[next];

    assert(openAfter == to_mathint(next) && lengthBefore > 0 => (newCutoff - lastCutoff) % lengthBefore == 0,
        "request windows stay on one grid of whole epoch lengths");
}
