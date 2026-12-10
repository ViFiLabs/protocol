// A covered mark over an empty venue keeps the float and the books. Own file: its own conf and killer.

import "../../shared/env.spec";
import "../../shared/math.spec";
import "../../ayc/BaseAYCAdapter/setup/BaseAYCAdapter_cvl.spec";
import "../setup/venues/MetaVifi_venue_slice_mark_backing_definitions.spec";
import "../setup/venues/MetaVifi_venue_slice_mark_empty_definitions.spec";

// --- unit_tests ---

// MV-UT-234: a covered mark with any venue empty keeps the float and every book and lowers no other watermark.
// NOTE: Empty and covered as for the cleared watermark: principal and value read zero, empty venues counted at zero.
rule utMvACoveredMarkOverAnEmptyVenueKeepsTheFloatAndTheBooks(env e, uint256 aU, uint256 tU) {
    setupMvVenueSlice(e);

    bool twoStandIns = mvVenueSliceListsTheTwoStandIns();
    bool idsDistinct = mvVenueSliceIdsDistinct();
    bool emptyA = mvVenueSliceFirstEmpty(e);
    bool emptyB = mvVenueSliceSecondEmpty(e);
    uint256 n = _WaterfallMark.currencyCount();
    bytes32 c0 = _WaterfallMark.currencyAt(0);
    bytes32 c1 = _WaterfallMark.currencyAt(1);
    bytes32 c2 = _WaterfallMark.currencyAt(2);
    mathint books = (n > 0 ? mvVenueSliceBooks(c0) : 0) + (n > 1 ? mvVenueSliceBooks(c1) : 0)
        + (n > 2 ? mvVenueSliceBooks(c2) : 0);
    mathint backing = mvVenueSliceBackingEmptyAtZero(e, emptyA, emptyB);
    bool covered = n <= 3 && backing >= aU + tU + books;

    uint256 markedA = _WaterfallMark.watermarkOf(_AycVenueA);
    uint256 markedB = _WaterfallMark.watermarkOf(_AycVenueB);
    uint256 s0 = _WaterfallMark.escrowOf(c0);
    uint256 h0 = _WaterfallMark.hubOf(c0);
    uint256 q0 = _WaterfallMark.vaultFeeOf(c0);
    uint256 b0 = _WaterfallMark.rentOf(c0);
    uint256 s1 = _WaterfallMark.escrowOf(c1);
    uint256 h1 = _WaterfallMark.hubOf(c1);
    uint256 q1 = _WaterfallMark.vaultFeeOf(c1);
    uint256 b1 = _WaterfallMark.rentOf(c1);
    uint256 s2 = _WaterfallMark.escrowOf(c2);
    uint256 h2 = _WaterfallMark.hubOf(c2);
    uint256 q2 = _WaterfallMark.vaultFeeOf(c2);
    uint256 b2 = _WaterfallMark.rentOf(c2);

    uint256 y;
    uint256 newAU;
    uint256 shortfall;
    y, newAU, shortfall = _WaterfallMark.markYield(e, aU, tU);

    // UNSAFE: the registry lists the two stand-ins, a single venue is cut
    assert(twoStandIns && idsDistinct && (emptyA || emptyB) && covered
        => newAU == aU && (emptyA || _WaterfallMark.watermarkOf(_AycVenueA) >= markedA)
            && (emptyB || _WaterfallMark.watermarkOf(_AycVenueB) >= markedB)
            && mvVenueSliceBooksKept(c0, s0, h0, q0, b0) && mvVenueSliceBooksKept(c1, s1, h1, q1, b1)
            && mvVenueSliceBooksKept(c2, s2, h2, q2, b2),
        "an empty venue's covered mark takes from no book or float");
}
