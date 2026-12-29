// The live fee book rule restated for the venue loss on a payout. Own file: new rules only, so the old files and
// their runs keep their closures; its *_venue_loss_*_run files add each setup, as the old run files do.

import "MetaVifi_variable_transitions.spec";
import "../setup/venues/MetaVifi_venue_loss_past_float.spec";

// --- variable_transitions ---

// MV-VT-08a: outside swaps, marks, raises and terminations, vault fees lose only venue loss past the float.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
// NOTE: MV-VT-08 restated: the code books a payout's venue loss past the free float against the live vault fee book.
// NOTE: writeDown books one venue's fall, watermark to w, on the free float, then the hub, then this book.
rule vtMvLiveFeeBookFallsOutsideTheMarkAtMostByTheVenueLossPastTheFloat(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    SETUP_MV(e, e);
    setupMvVenueLossRecord();

    bool liveBefore = !ghostMvOneCurrencyTerminated;
    mathint feeBookBefore = ghostMvOneCurrencyQU256;
    mathint hubBefore = ghostMvOneCurrencyHU256;
    mathint freeBefore = ghostMvAU256 > ghostMvAResU256 ? ghostMvAU256 - ghostMvAResU256 : 0;
    mathint markedBefore = ghostMvAycMarked256[ghostMvVenueOne] + ghostMvAycMarked256[ghostMvVenueTwo];

    f(e, args);

    // The write-down's fall of the watermarks past the free float and the hub, which pay before the fee book.
    mathint fallen = markedBefore - ghostMvAycMarked256[ghostMvVenueOne] - ghostMvAycMarked256[ghostMvVenueTwo];
    mathint writtenPast = fallen > freeBefore + hubBefore ? fallen - freeBefore - hubBefore : 0;
    mathint allowed = f.selector == sig:writeDown(address, uint256, bytes32).selector
        ? writtenPast : MV_VENUE_LOSS_PAST_FLOAT();

    assert(liveBefore && !ghostMvOneCurrencyTerminated
        && f.selector != sig:markYield().selector && f.selector != sig:realizeForLoss().selector
        => feeBookBefore - ghostMvOneCurrencyQU256 <= allowed,
        "outside the mark, a realization or a close, a live fee book falls by at most the venue loss past the float");
}
