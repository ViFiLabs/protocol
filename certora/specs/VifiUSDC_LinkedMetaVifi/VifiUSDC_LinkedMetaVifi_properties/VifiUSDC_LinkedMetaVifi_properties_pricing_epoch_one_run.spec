// Entry file for epoch 1's pricing and its refusal inside a running operation, from one start. Own file: that start.

import "VifiUSDC_LinkedMetaVifi_properties.spec";

// AycLib.value adds up the listed venues, and the start below lists none.
override function libWaterfallVenueValueKeyedCVL() returns uint256 {
    return 0;
}

// Epoch 1 due for pricing: the vault deployed at Unix 1793059190 with the config's epochs, one deposit of one dollar at
// no fee, its whole 1e18 shares asked back before epoch 1 closed, and no call since. The pricing reads no user's row.
function umPinEpochOneDueForPricing(env e) {
    uint64 epoch = 1;
    uint64 next = 2;
    address usdc = _MetaVifi.usdc();
    umPinTheDeployedSettings();
    require(ghostVuEpochIndex64 == 1 && ghostVuSettlementEpoch64 == 1
        && (forall uint64 ep. !ghostVuEpochFulfilled[ep]), "SCOPE: epoch 1 alone was opened, and no epoch is priced");
    require(ghostVuEpochCutoffTime64[epoch] == 1794268790 && ghostVuEpochEligibleTime64[epoch] == 1794873590
        && ghostVuEpochCutoffTime64[next] == 0 && ghostVuEpochEligibleTime64[next] == 0,
        "SCOPE: epoch 1 closes 14 days after the deployment and waits 7 more; epoch 2 is not opened yet");
    require(e.block.timestamp >= 1794873590 && e.block.timestamp < 1795478390,
        "SCOPE: the call comes in the 7 days after epoch 1 is due");
    require(ghostVuEpochSharesRequested256[epoch] == 10^18 && ghostVuEpochSharesRequested256[next] == 0,
        "SCOPE: all 1e18 shares asked back in epoch 1");
    require(ghostERC20TotalSupply256[_VifiUSDC] == 10^18 && ghostERC20Balances128[_VifiUSDC][_VifiUSDC] == 10^18,
        "SCOPE: the vault holds the whole supply, as the request hands it in");
    require(ghostVuEpochObligation256[epoch] == 0 && ghostVuEpochObligation256[next] == 0
        && ghostVuEpochPaid256[epoch] == 0 && ghostVuEpochPaid256[next] == 0 && ghostVuEpochPE256[epoch] == 0
        && ghostVuOutstandingObligation256 == 0, "SCOPE: nothing owed or paid yet");
    require(ghostVuEpochClaimedShares256[epoch] == 0 && ghostVuEpochDelivered256[epoch] == 0,
        "SCOPE: nothing claimed yet");
    require(ghostVuEpochExitFeeBps16[epoch] == 0 && ghostVuEpochExitFeeBps16[next] == 0,
        "SCOPE: epoch 1 opened with no exit fee");
    require(ghostVuLastFeeAccrual64 >= 1793059190 && ghostVuLastFeeAccrual64 < 1794268790,
        "SCOPE: the last fee accrual at the deposit, between the deployment and epoch 1's close");
    require(ghostVuHighWaterMark256 == 10^18, "SCOPE: the high-water mark at one dollar, as the first deposit sets it");
    require(ghostMvAU256 == 1000000 && ghostMvAResU256 == 0,
        "SCOPE: the deposited dollar is the core's float, none of it reserved");
    require(ghostERC20Balances128[usdc][_MetaVifi] == 1000000 && ghostERC20Balances128[usdc][_VifiUSDC] == 0,
        "SCOPE: the core holds the dollar idle, the vault none");
    require(!ghostVifiKeeperMarkRefuses[0], "SCOPE: the keeper's mark goes through");
    umPinTheMintPointAddresses(e, e.msg.sender);
}

// The scene's valid-state setup word for word, then the start above.
override function setupVifiUSDCLinkedMetaVifiValidState(env e) {
    setupVifiUSDCLinkedMetaVifi(e);
    requireVifiUSDCLinkedMetaVifiInvariants(e);
    umPinEpochOneDueForPricing(e);
}

// NOTE: Both rules as written, over the setup above; properties.conf takes them from any start.
use rule hlUmFulfillEpochReservesExactlyWhatTheEpochsRecordPaid;
// NOTE: The rule above completes the same call from the same start, so here only the running operation refuses it.
use rule rvUmFulfillEpochRefusesInsideACoreDoor;
