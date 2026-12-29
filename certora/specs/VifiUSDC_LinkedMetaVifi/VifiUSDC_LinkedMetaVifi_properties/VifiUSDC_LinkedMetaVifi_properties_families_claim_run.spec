// Entry file for the funding, share and cash rules at a claim, from one start. Own file: that start.

import "VifiUSDC_LinkedMetaVifi_properties_families.spec";
import "../setup/VifiUSDC_LinkedMetaVifi_properties_families_claim_definitions.spec";

// AycLib.value adds up the listed venues, and the start below lists none.
override function libWaterfallVenueValueKeyedCVL() returns uint256 {
    return 0;
}

// The scene's valid-state setup word for word, then the vault's own invariants and the claims' start.
override function setupVifiUSDCLinkedMetaVifiValidState(env e) {
    setupVifiUSDCLinkedMetaVifi(e);
    requireVifiUSDCLinkedMetaVifiInvariants(e);
    requireVifiUSDCInvariants(e);
    umPinTheOneClaimAsPriced(e);
}

// NOTE: The three rules as written, over the setup above, at redeem and withdraw alone; properties_families.conf takes
// them from any start at every function.
use rule hlUmACallThatRecordsFundingReservesExactlyThatMuch;
use rule hlUmNewSharesCostExactlyWhatReachesTheCore;
use rule hlUmNoCallMovesTheVaultsUsdcButAClaimPaidToItself;
