// A deposit preview never promises more shares, nor a mint preview less USDC, than the call then gives or takes. Own file: by topic only.

import "../VifiUSDC_state/VifiUSDC_valid_state.spec";
import "../setup/core/VifiUSDC_solo.spec";
import "../setup/high_level/VifiUSDC_high_level_preview_pending_gain_definitions.spec";

// A deposit's and a mint's previews against the call they quote, a venue's paid-out gain pending in the core; the
// keeper's mark books what the core's markYield books at this scope.

// The scene's neighbour models, bound at every setup.
override function setupVifiUSDCModels() {
    setupVifiUSDCNeighbours();
}

// SAFE: the core's termination gate, a free answer from the previews' own ghost (MetaVifi.terminationPending)
override function vuCoreTerminationPendingCVL() returns bool {
    return ghostVuPgTerminationPending;
}

// The core's markYield at this scope, in place of the model's free redraw: the venue's gain over its watermark and
// the pending gain, each booked up to what it holds; the NAV rises by at most what is booked; nothing else moves.
override function onMarkVifiKeeperCVL(env e) {
    address venue = ghostVuPgVenue;
    mathint marked = ghostMvCvlAycMarked256[venue];
    mathint live = ghostVuPgVenueValue256[venue];
    uint256 bookedGain;
    uint256 bookedPending;
    uint256 rest;
    require(live >= marked, "SCOPE: the venue reads at or above its watermark, so the mark books no loss");
    require(to_mathint(bookedGain) <= live - marked,
        "SAFE: the gain branch books at most the venue's value over its watermark (WaterfallLib._markGain)");
    require(to_mathint(bookedPending) <= ghostVuPgPendingGain256,
        "SAFE: the pending credit books at most the gain the registry holds (WaterfallLib.markYield)");
    require(to_mathint(rest) >= ghostMvCvlNavRest256
        && to_mathint(rest) <= ghostMvCvlNavRest256 + (bookedGain + bookedPending) * USDC_TO_WAD_VU_CVL(),
        "SAFE: a credit to live escrows lifts the NAV by at most itself, exit equity floored (WaterfallLib.navWad)");
    ghostMvCvlNavRest256 = rest;
    ghostMvCvlAycMarked256[venue] = marked + bookedGain;
    ghostVuPgPendingGain256 = ghostVuPgPendingGain256 - bookedPending;
}

// --- high_level ---

// VU-HL-99a: with no fees and no venue under watermark, a deposit preview never overstates the shares.
// NOTE: One listed venue at or above its watermark, no fee; the preview is read in the state the deposit starts from.
// UNSAFE: one venue is listed; we lose longer lists
rule hlVuADepositPreviewNeverPromisesMoreSharesThanTheDepositMints(env e, uint256 assets, address receiver) {
    setupVifiUSDCValidState(e);
    vuPgScene();

    uint256 promised = previewDeposit(e, assets);
    uint256 minted = deposit(e, assets, receiver);

    assert(minted >= promised, "the deposit mints at least the shares its preview promised");
}

// VU-HL-99b: with no fees and no venue under watermark, a mint preview never understates the charge.
// NOTE: One listed venue at or above its watermark, no fee; the preview is read in the state the mint starts from.
// UNSAFE: one venue is listed; we lose longer lists
rule hlVuAMintPreviewNeverAsksLessUsdcThanTheMintCharges(env e, uint256 shares, address receiver) {
    setupVifiUSDCValidState(e);
    vuPgScene();

    uint256 quoted = previewMint(e, shares);
    uint256 charged = mint(e, shares, receiver);

    assert(charged <= quoted, "the mint charges at most the USDC its preview quoted");
}

