// The start of the claims in epoch 1: priced, paid in full, and asked for by the caller alone.

import "VifiUSDC_LinkedMetaVifi_properties_capacity_views_reach_definitions.spec";
import "VifiUSDC_LinkedMetaVifi_properties_real_start_definitions.spec";

// Epoch 1 as its pricing leaves it: one dollar owed, set aside and held idle, the caller its only claimant. The setup
// sees no receiver, so the caller stands for it, and the rules leave the receiver free.
function umPinTheOneClaimAsPriced(env e) {
    uint64 epoch = 1;
    umPinCapacityClaimPoint(e, e.msg.sender, e.msg.sender, _VifiUSDC.asset());
    umPinTheClaimPointAsPriced(e, e.msg.sender);
    require(forall address other. other != e.msg.sender => ghostVuControllerEpochsLength[other] == 0
        && ghostVuRequested256[epoch][other] == 0 && ghostVuClaimed256[epoch][other] == 0,
        "SCOPE: nobody else has ever asked shares back");
}
