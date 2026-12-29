// The two venue reads of the waterfall slice's mark, which compiles no venue: one answer per venue in each rule.

import "MetaVifi_waterfall_slice_read_word.spec";

// Never written, so a venue answers every read in a rule alike: the mark reads each listed venue once, by two views.
methods {
    // SAFE: any answer is one a listed venue can give: the core admits a contract with code and bounds no answer
    // SAFE: the mark meets a refusal as a stale time; no rule here runs delistAdapter, deployIdle or fund, which differ
    function _.valuationInUSDC() external => wfVenueValueCVL(calledContract) expect uint256 UNRESOLVED;
    // SAFE: a free time per venue reaches both sides of the age window, a trusted venue and a stale one
    function _.priceUpdatedAt() external => wfVenuePriceTimeCVL(calledContract) expect uint256 UNRESOLVED;
}
