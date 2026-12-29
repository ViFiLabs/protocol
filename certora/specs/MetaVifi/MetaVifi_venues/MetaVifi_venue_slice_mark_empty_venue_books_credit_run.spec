// Entry file for the empty venue books rule, the books kept as one total. Own file: that total and its two overrides.

import "MetaVifi_venue_slice_mark_empty_venue_books.spec";
import "../setup/venues/MetaVifi_venue_slice_covered_mark_credit_definitions.spec";

// NOTE: The rule as written; only how the mark sums and splits the books changes.
use rule hlMvACoveredMarkOverAnEmptyVenueKeepsTheFloatAndTheBooks;

// PROVER: the same test of the list, with the books' total set before the mark
override function mvVenueSliceListsTheTwoStandIns() returns bool {
    setupMvCoveredMarkTotals();
    return _WaterfallMark.venueCount() == 2 && _WaterfallMark.venueAt(0) == _AycVenueA
        && _WaterfallMark.venueAt(1) == _AycVenueB;
}

// PROVER: the same test of the four books, and no loss stage was asked to take from any
override function mvVenueSliceBooksKept(bytes32 id, uint256 sU, uint256 hU, uint256 qU, uint256 bU) returns bool {
    return !ghostMvCoveredMarkStageAsked && _WaterfallMark.escrowOf(id) >= sU && _WaterfallMark.hubOf(id) >= hU
        && _WaterfallMark.vaultFeeOf(id) >= qU && _WaterfallMark.rentOf(id) >= bU;
}
