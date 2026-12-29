// Entry file for the pro rata rent claim after a venue's loss cut the rent. Own file: that start.

import "MetaVifi_LinkedssAMMHook_properties_rent_pro_rata.spec";
import "setup/MetaVifi_LinkedssAMMHook_rent_after_loss_definitions.spec";

// The scene's valid-state setup word for word, then the start of the second Guarantor's rent claim.
override function setupMetaVifiLinkedssAMMHookValidState(env e) {
    setupMetaVifiLinkedssAMMHook(e);
    requireMetaVifiLinkedssAMMHookInvariants(e);
    setupMsRentAfterLossStart(e);
}

// No venue is listed, so the loss check counts none.
override function libWaterfallVenueValueCVL() returns uint256 {
    return msRentNoVenueLeft();
}

// The rent a holder can claim, the scene's own text, for the second Guarantor alone.
override function msClaimableRentWad(address h) returns mathint {
    msRentTheSecondClaims(h);
    return ghostSsRentPendingOf256[h] + _ssAMMHook.earnedSinceExt(h, _ssAMMHook.rentIndexExt());
}

// NOTE: The rule as written, over the three functions above; properties_rent_pro_rata.conf takes it from any start.
use rule hlMsRentClaimPaysTheClaimableRentProRataToTheRentBook;
