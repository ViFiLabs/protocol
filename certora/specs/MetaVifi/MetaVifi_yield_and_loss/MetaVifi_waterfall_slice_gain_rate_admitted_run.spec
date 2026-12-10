// Entry file for the mark's gain rate rule over the slice's start, ids, books and venue. Own file: those premises.

import "MetaVifi_waterfall_slice_gain_rate.spec";
import "../setup/waterfall/MetaVifi_waterfall_slice_gain_rate_admitted_definitions.spec";
import "../setup/waterfall/MetaVifi_waterfall_slice_gain_rate_books_definitions.spec";
import "../setup/venues/MetaVifi_venue_gas_caps_admitted_definitions.spec";
import "../setup/waterfall/MetaVifi_waterfall_slice_admitted_start_definitions.spec";

// The balance read word for word, after the slice's start, the registry's ids and the books within supply: the
// mark's one token read, of the core's USDC, comes before it writes any book.
override function wfTokenBalanceCVL(address token, address account) returns uint256 {
    requireWfStartAsHeld(token);
    requireWfRateIdsDistinct();
    requireWfRateBooksWithinSupply(token);
    return ghostWfTokenBalance[token][account];
}

// The value read word for word, after the venue's gas caps as listAdapter admits them: the mark's first call to a
// listed venue, the one the read cap is forwarded to.
override function wfVenueValueCVL(address venue) returns uint256 {
    requireMvVenueGasCapsAsListed(venue);
    return ghostWfVenueValue[venue];
}

// The price time read word for word, after the venue's price age as listAdapter admits it. The mark loads that age
// only in its trust test, right after this read, and reads listed venues only.
override function wfVenuePriceTimeCVL(address venue) returns uint256 {
    requireWfRateVenueAgeAsListed(venue);
    return ghostWfVenuePriceTime[venue];
}

// NOTE: The rule as written, over the setup above.
use rule utMvAMarkBooksAtMostAWeekAtTheTopGainRate;
