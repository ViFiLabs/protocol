// With the venue all marked, none pending and no entry fee, a deposit preview prices at the live NAV. Own file: by topic only.

import "../VifiUSDC_state/VifiUSDC_valid_state.spec";
import "../setup/core/VifiUSDC_solo.spec";
import "../setup/high_level/VifiUSDC_high_level_preview_pending_gain_definitions.spec";

// A deposit preview against the share conversion on the fixed code, the preview's venue reads answered by the
// previews' scene.

// The scene's neighbour models, bound at every setup.
override function setupVifiUSDCModels() {
    setupVifiUSDCNeighbours();
}

// SAFE: the core's termination gate, a free answer from the previews' own ghost (MetaVifi.terminationPending)
override function vuCoreTerminationPendingCVL() returns bool {
    return ghostVuPgTerminationPending;
}

// The keeper's mark moves the core's marks, which the core model redraws.
override function onMarkVifiKeeperCVL(env e) {
    mvMarkYieldEffectCVL();
}

// --- high_level ---

// VU-HL-92a: with no unmarked gain, pending gain or entry fee, deposit previews use the live NAV.
// NOTE: The fixed preview adds each listed venue's live value over its watermark and the pending gain; one venue here.
// UNSAFE: one venue is listed; we lose longer lists
rule hlVuAPreviewWithTheListedVenueMarkedPricesAtTheLiveNav(env e, uint256 assets) {
    setupVifiUSDCValidState(e);
    require(ghostVuEntryFeeBps16 == 0, "SCOPE: no entry fee, so both views take one net");
    require(ghostVuPgVenueValue256[ghostVuPgVenue] <= ghostMvCvlAycMarked256[ghostVuPgVenue],
        "SCOPE: the listed venue's live value is all marked, at or below its watermark");
    require(ghostVuPgPendingGain256 == 0, "SCOPE: no paid-out gain pending");

    assert(previewDeposit(e, assets) == convertToShares(e, assets),
        "a preview with no unmarked gain prices at the live NAV");
}
