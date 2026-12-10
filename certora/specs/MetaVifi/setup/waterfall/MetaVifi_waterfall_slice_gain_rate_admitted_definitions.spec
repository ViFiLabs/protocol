// A listed venue's price age as AycLib's listAdapter admits it, for the admitted run files that read it.

// AycLib's AYC_MAX_AGE_MIN and AYC_MAX_AGE_MAX, one day and thirty days in seconds.
definition WF_RATE_MAX_AGE_MIN_CVL() returns mathint = 86400;
definition WF_RATE_MAX_AGE_MAX_CVL() returns mathint = 2592000;

// listAdapter writes a venue's params whole at its listing, refusing any other price age, and no setter writes it
// while the venue stays on the list.
function requireWfRateVenueAgeAsListed(address venue) {
    require(currentContract.ayc.params[venue].maxAge >= WF_RATE_MAX_AGE_MIN_CVL()
        && currentContract.ayc.params[venue].maxAge <= WF_RATE_MAX_AGE_MAX_CVL(),
        "SAFE: listAdapter admits a price age of 1 to 30 days, and no setter writes it");
}
