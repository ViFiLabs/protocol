// A second mark with nothing changed books no loss, and what it can gain. Own file: by topic only.

import "../../shared/env.spec";
import "../../shared/math.spec";
import "../setup/waterfall/MetaVifi_waterfall_slice_high_level_definitions.spec";
import "../setup/waterfall/MetaVifi_waterfall_slice_venues.spec";

// MV-HL-34: a second mark in the same block with nothing changed books no loss.
rule hlMvASecondMarkWithNothingChangedBooksNoLoss(env e, uint256 aU, uint256 tU) {
    uint256 n = _WaterfallMark.currencyCount();
    bytes32 c0 = _WaterfallMark.currencyAt(0);
    bytes32 c1 = _WaterfallMark.currencyAt(1);
    bytes32 c2 = _WaterfallMark.currencyAt(2);
    require((n <= 1 || c0 != c1) && (n <= 2 || (c2 != c0 && c2 != c1)),
        "TRUSTED: the factory registers an id once (CurrencyExists)");

    uint256 y1;
    uint256 a1;
    uint256 s1;
    y1, a1, s1 = _WaterfallMark.markYield(e, aU, tU);
    mathint booksBetween = mvWaterfallBooks(a1);

    uint256 y2;
    uint256 a2;
    uint256 s2;
    y2, a2, s2 = _WaterfallMark.markYield(e, a1, tU);

    assert(a2 == a1 && mvWaterfallBooks(a2) >= booksBetween,
        "the second mark lowers neither the float nor the books");
}

// MV-HL-35: a same-block second mark gains at most one unit per venue for each extra currency.
rule hlMvASecondMarkBooksAtMostTheRoundingRemainder(env e, uint256 aU, uint256 tU) {
    uint256 n = _WaterfallMark.currencyCount();
    bool distinct = n < 2 || _WaterfallMark.currencyAt(0) != _WaterfallMark.currencyAt(1);
    mathint venues = _WaterfallMark.venueCount();
    uint256 y1;
    uint256 a1;
    uint256 s1;
    y1, a1, s1 = _WaterfallMark.markYield(e, aU, tU);

    uint256 y2;
    uint256 a2;
    uint256 s2;
    y2, a2, s2 = _WaterfallMark.markYield(e, a1, tU);

    mathint dust = n > 0 ? venues * (n - 1) : 0;
    assert(distinct => y2 <= dust, "the second gain stays within a unit per venue for each extra currency");
}
