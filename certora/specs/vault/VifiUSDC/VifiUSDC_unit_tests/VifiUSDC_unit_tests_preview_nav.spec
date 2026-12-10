// With gains marked, a deposit preview prices at the live NAV, or can offer fewer shares than the conversion. Own file: by topic only.

import "../VifiUSDC_state/VifiUSDC_valid_state.spec";
import "../setup/core/VifiUSDC_solo.spec";

// The scene's neighbour models, bound at every setup.
override function setupVifiUSDCModels() {
    setupVifiUSDCNeighbours();
}

// The keeper's mark moves the core's marks, which the core model redraws.
override function onMarkVifiKeeperCVL(env e) {
    mvMarkYieldEffectCVL();
}

// --- unit_tests ---

// VU-UT-38: with the venue gain all marked, a deposit preview prices at the live NAV, as convertToShares does.
rule utVuAPreviewWithTheVenueGainMarkedPricesAtTheLiveNav(env e, address venue, uint256 assets) {
    setupVifiUSDCValidState(e);
    require(ghostVuEntryFeeBps16 == 0, "SCOPE: no entry fee, so both views take one net");
    require(venue != 0 && ghostMvCvlAycTotal256 == ghostMvCvlAycMarked256[venue],
        "SCOPE: one venue holds the AYC position, its gain all marked");

    assert(previewDeposit(e, assets) == convertToShares(e, assets),
        "a preview with no unmarked gain prices at the live NAV");
}

// --- reachability ---

// VU-RC-23: with all venue gains recorded, a deposit preview can offer fewer shares than the share conversion.
rule rcVuAPreviewWithTheVenueGainMarkedCanPromiseFewerShares(env e, address venue, uint256 assets) {
    setupVifiUSDCValidState(e);
    require(ghostVuEntryFeeBps16 == 0, "SCOPE: no entry fee, so both views take one net");
    require(venue != 0 && ghostMvCvlAycTotal256 == ghostMvCvlAycMarked256[venue],
        "SCOPE: one venue holds the AYC position, its gain all marked");

    satisfy(previewDeposit(e, assets) < convertToShares(e, assets), "a preview promises fewer shares than it prices");
}
