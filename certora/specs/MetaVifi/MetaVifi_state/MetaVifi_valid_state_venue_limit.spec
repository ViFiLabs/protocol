// The core's venue list keeps to its limit. Own file: other core scenes import it without this one's setup.

// SAFE: retyped file level AYC_MAX_VENUES of AycLib, with no getter.
definition VENUE_LIST_LIMIT_MV_CVL() returns mathint = 4;

// The functions the invariant here is not checked over; each run file widens it by its own list.
definition VENUE_LIST_EXCLUDED_FUNCTION_MV(method f) returns bool = f.isView || f.isPure || f.isFallback;

// MV-VS-129: the core lists at most four venues.
// UNSAFE: with four venues listed, calls that read them all are unchecked, except listing and delisting
invariant venueListHoldsAtMostFourVenues()
    ghostMvAycVenuesLength <= VENUE_LIST_LIMIT_MV_CVL()
filtered { f -> !VENUE_LIST_EXCLUDED_FUNCTION_MV(f) }
