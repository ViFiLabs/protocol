// A venue deposit and its watermark against the venue's value. Own file: the deposit value definitions' scene.

import "../setup/venues/MetaVifi_high_level_deploy_idle_value_definitions.spec";

// --- high_level ---

// MV-HL-318: a deposit raises its venue's watermark by at most the rise in the venue's value.
rule hlMvADepositRaisesTheWatermarkByAtMostTheValueRise(env e, address venue, uint256 amount) {
    SETUP_MV(e, e);

    bool standIn = venue == _AycVenueA || venue == _AycVenueB;
    mathint markedBefore = ghostMvAycMarked256[venue];
    mathint valueBefore = mvVenueValueNowCVL(venue);

    _MetaVifi.deployIdle(e, venue, amount);

    mathint valueAfter = mvVenueValueNowCVL(venue);
    mathint valueRise = valueAfter > valueBefore ? valueAfter - valueBefore : 0;
    assert(standIn => ghostMvAycMarked256[venue] - markedBefore <= valueRise,
        "a deposit raises its venue's watermark by no more than the venue's value rose");
}
