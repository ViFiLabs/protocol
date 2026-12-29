// Entry file for the management fee that a fee reset books for the manager, from one start. Own file: that start.

import "VifiUSDC_LinkedMetaVifi_properties_settlement_fees_governance.spec";
import "../setup/VifiUSDC_LinkedMetaVifi_properties_launch_fees_start_definitions.spec";

// AycLib.value adds up the listed venues, and the start below lists none.
override function libWaterfallVenueValueKeyedCVL() returns uint256 {
    return 0;
}

// The governance set a management fee of 2% a year after the first deposit, and one day has passed. Epoch 1 is open.
function umPinOneDayOfManagementFee(env e) {
    uint64 epoch = 1;
    umPinTheFirstDollarAtLaunchFees(e);
    require(ghostVuMgmtFeeBps16 == 200, "SCOPE: a management fee of 200 bps a year, the highest the vault takes");
    require(ghostVuLastFeeAccrual64 >= 1793059190 && to_mathint(e.block.timestamp) == ghostVuLastFeeAccrual64 + 86400
        && e.block.timestamp < 1794268790,
        "SCOPE: one day since the management fee was set, after the deployment and before epoch 1 closes");
    require(ghostVuEpochSharesRequested256[epoch] == 0 && ghostERC20Balances128[_VifiUSDC][_VifiUSDC] == 0,
        "SCOPE: no share asked back or handed in to the vault");
}

// The scene's valid-state setup word for word, then the start above.
override function setupVifiUSDCLinkedMetaVifiValidState(env e) {
    setupVifiUSDCLinkedMetaVifi(e);
    requireVifiUSDCLinkedMetaVifiInvariants(e);
    umPinOneDayOfManagementFee(e);
}

// NOTE: Both rules as written, over the setup above; properties_settlement_fees_governance.conf takes them from any
// start. Here every reset that completes books the day's fee, the case the first rule is about.
use rule hlUmSetFeesBooksFeesOnlyOnceTheSettlementEpochIsFunded;
use rule rcUmSetFeesCanBookAQueuedFeeIntoThePurse;
