// Entry file for the exit fee that epoch 1's pricing books for the manager, from one start. Own file: that start.

import "VifiUSDC_LinkedMetaVifi_properties_settlement_fees.spec";
import "VifiUSDC_LinkedMetaVifi_properties_settlement_fees_reach.spec";
import "../setup/VifiUSDC_LinkedMetaVifi_properties_launch_fees_start_definitions.spec";

// AycLib.value adds up the listed venues, and the start below lists none.
override function libWaterfallVenueValueKeyedCVL() returns uint256 {
    return 0;
}

// The first depositor asked all shares back before epoch 1 closed, and epoch 1 is due. No call has come since.
function umPinTheLaunchEpochDueForPricing(env e) {
    uint64 epoch = 1;
    umPinTheFirstDollarAtLaunchFees(e);
    // (config: config.toml vault_fees.management_bps)
    require(ghostVuMgmtFeeBps16 == 0, "SCOPE: no management fee, as the deployment's config sets");
    require(ghostVuLastFeeAccrual64 >= 1793059190 && ghostVuLastFeeAccrual64 < 1794268790,
        "SCOPE: the last fee accrual at the deposit, between the deployment and epoch 1's close");
    require(ghostVuEpochSharesRequested256[epoch] == UM_LAUNCH_SHARES()
        && ghostERC20Balances128[_VifiUSDC][_VifiUSDC] == UM_LAUNCH_SHARES(),
        "SCOPE: every share asked back in epoch 1, and held by the vault since");
    require(e.block.timestamp >= 1794873590 && e.block.timestamp < 1795478390,
        "SCOPE: the call comes in the 7 days after epoch 1 is due");
}

// The scene's valid-state setup word for word, then the start above.
override function setupVifiUSDCLinkedMetaVifiValidState(env e) {
    setupVifiUSDCLinkedMetaVifi(e);
    requireVifiUSDCLinkedMetaVifiInvariants(e);
    umPinTheLaunchEpochDueForPricing(e);
}

// NOTE: The rule as written, over the setup above; properties_settlement_fees.conf takes it from any start.
use rule hlUmFulfillEpochBooksFeesOnlyOnceTheSettlementEpochIsFunded;

// NOTE: The rule as written, over the setup above; properties_settlement_fees_reach.conf takes it from any start.
use rule rcUmFulfillEpochCanBookAQueuedFeeIntoThePurse;
