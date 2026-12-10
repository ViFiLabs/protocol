// A listed venue's price age and gas caps as AycLib's listAdapter admits them, which the no-live gain admitted run
// file imports.

// AycLib's AYC_MAX_AGE_MIN and AYC_MAX_AGE_MAX, one day and thirty days in seconds.
definition WF_GAIN_MAX_AGE_MIN_CVL() returns mathint = 86400;
definition WF_GAIN_MAX_AGE_MAX_CVL() returns mathint = 2592000;

// AycLib's AYC_READ_GAS_MIN, AYC_READ_GAS_MAX, AYC_WRITE_GAS_MIN and AYC_WRITE_GAS_MAX.
definition WF_GAIN_READ_GAS_MIN_CVL() returns mathint = 50000;
definition WF_GAIN_READ_GAS_MAX_CVL() returns mathint = 1200000;
definition WF_GAIN_WRITE_GAS_MIN_CVL() returns mathint = 150000;
definition WF_GAIN_WRITE_GAS_MAX_CVL() returns mathint = 3000000;

// listAdapter writes a venue's params whole at its listing, refusing any other price age or gas cap; stepAdapterCap
// rewrites the caps only past the same check, and nothing else writes them while the venue stays on the list.
function requireWfGainVenueAsAdmitted(address venue) {
    require(ghostWfGainMaxAge[venue] >= WF_GAIN_MAX_AGE_MIN_CVL()
        && ghostWfGainMaxAge[venue] <= WF_GAIN_MAX_AGE_MAX_CVL(),
        "SAFE: listAdapter admits a price age of 1 to 30 days, and no setter writes it");
    require(currentContract.ayc.params[venue].readGas >= WF_GAIN_READ_GAS_MIN_CVL()
        && currentContract.ayc.params[venue].readGas <= WF_GAIN_READ_GAS_MAX_CVL()
        && currentContract.ayc.params[venue].writeGas >= WF_GAIN_WRITE_GAS_MIN_CVL()
        && currentContract.ayc.params[venue].writeGas <= WF_GAIN_WRITE_GAS_MAX_CVL(),
        "SAFE: listAdapter and stepAdapterCap write a listed venue's gas caps only past _requireGasCaps");
}

// The idle float plus the venue's value, books in USDC units. The rule's backed gain then holds the float and the
// purse it is passed under the supply too.
function requireWfGainBooksWithinSupply(env e, address venue) {
    require(ghostWfTokenBalance[_WaterfallMark.usdcToken(e)][_WaterfallMark] + ghostWfVenueValue[venue] <= max_uint128,
        "UNSAFE: the idle float plus the venue's value, USDC units, fit the token's 128-bit supply");
}
