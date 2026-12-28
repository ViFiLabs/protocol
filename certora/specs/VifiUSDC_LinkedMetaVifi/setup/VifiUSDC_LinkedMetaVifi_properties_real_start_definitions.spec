// Starts a real vault and core can hold: the deployment's settings, and epoch 1 priced at one dollar a share.

import "VifiUSDC_LinkedMetaVifi_properties_deposit_point_definitions.spec";
import "VifiUSDC_LinkedMetaVifi_properties_mint_point_definitions.spec";

// The vault and the core as deployed, no fee ever set, no currency registered and no venue listed.
function umPinTheDeployedSettings() {
    // (config: config.toml vault_epochs.cooldown_seconds, vault_epochs.epoch_length_seconds)
    require(ghostVuCooldown64 == 604800 && ghostVuEpochLength64 == 1209600,
        "SCOPE: a cooldown of 7 days and epochs of 14, as the deployment's config sets");
    require(ghostVuEntryFeeBps16 == 0 && ghostVuExitFeeBps16 == 0 && ghostVuMgmtFeeBps16 == 0
        && ghostVuPerfFeeBps16 == 0 && ghostVuPendingFees256 == 0 && ghostVuFeeDustWad256 == 0 && ghostMvTU256 == 0,
        "SCOPE: no fee set yet, as the constructor leaves them, so none queued and none in the purse");
    // (config: config.toml ayc.ramp.initial_bps, ayc.ramp.step_bps, ayc.ramp.ceiling_bps, ayc.ramp.window)
    require(ghostMvAycRampInitialBps256 == 500 && ghostMvAycRampStepBps256 == 500
        && ghostMvAycRampCeilingBps256 == 4000 && ghostMvAycRampWindow256 == 604800,
        "SCOPE: the limits on a venue's cap at the deployment's config");
    require(ghostMvPausedUntil256 == 0, "SCOPE: no pause ever set");
    require(ghostMvCurrencyIdsLength == 0 && !ghostMvCurrencyTerminated[to_bytes32(0)],
        "SCOPE: no currency registered, so the empty id is not closed");
    require(ghostMvAycVenuesLength == 0, "SCOPE: no venue listed");
}

// Epoch 1 as fulfillEpoch leaves it: the vault deployed at Unix 1793059190, one deposit of one dollar, its whole 1e18
// shares requested in epoch 1 and burned as it is priced. The call comes before epoch 2 closes.
function umPinEpochOneAsPriced(env e) {
    uint64 epoch = 1;
    uint64 next = 2;
    require(ghostVuEpochIndex64 == 2 && (forall uint64 ep. ghostVuEpochFulfilled[ep] <=> ep == 1),
        "SCOPE: epoch 1 alone is priced, and epoch 2 is open");
    require(ghostVuEpochSharesRequested256[epoch] == 10^18 && ghostVuEpochPE256[epoch] == 10^18
        && ghostVuEpochObligation256[epoch] == 1000000 && ghostVuOutstandingObligation256 == 1000000,
        "SCOPE: epoch 1 owes one dollar for 1e18 shares, priced at one dollar a share");
    require(ghostVuEpochClaimedShares256[epoch] == 0 && ghostVuEpochDelivered256[epoch] == 0,
        "SCOPE: nothing of epoch 1 claimed");
    require(ghostVuEpochSharesRequested256[next] == 0 && ghostVuEpochObligation256[next] == 0
        && ghostVuEpochPaid256[next] == 0, "SCOPE: nothing asked or paid in epoch 2");
    require(ghostVuEpochExitFeeBps16[epoch] == 0 && ghostVuEpochExitFeeBps16[next] == 0,
        "SCOPE: both epochs opened with no exit fee");
    require(ghostVuEpochCutoffTime64[epoch] == 1794268790 && ghostVuEpochEligibleTime64[epoch] == 1794873590
        && ghostVuEpochCutoffTime64[next] == 1795478390 && ghostVuEpochEligibleTime64[next] == 1796083190,
        "SCOPE: epoch 1 closes 14 days after the deployment, epoch 2 14 days later, each waits 7 more");
    require(ghostVuLastFeeAccrual64 >= 1794873590 && ghostVuLastFeeAccrual64 <= e.block.timestamp
        && e.block.timestamp < 1795478390,
        "SCOPE: the last fee accrual at epoch 1's pricing, once eligible, and the call before epoch 2 closes");
    require(ghostVuHighWaterMark256 == 10^18, "SCOPE: the high-water mark at one dollar, as the first deposit sets it");
    require(ghostERC20TotalSupply256[_VifiUSDC] == 0 && ghostERC20Balances128[_VifiUSDC][_VifiUSDC] == 0,
        "SCOPE: no share left, the pricing burned them all");
}

// What the claim point leaves free, as the deployment and epoch 1's pricing write it.
function umPinTheClaimPointAsPriced(env e, address receiver) {
    umPinTheDeployedSettings();
    umPinEpochOneAsPriced(e);
    umPinTheMintPointAddresses(e, receiver);
}
