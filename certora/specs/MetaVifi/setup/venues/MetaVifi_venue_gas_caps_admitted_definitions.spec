// A listed venue's gas caps as the listing and cap functions admit them, which the fixed code's gain rate and venue
// status admitted run files import.

// AycLib's AYC_READ_GAS_MIN, AYC_READ_GAS_MAX, AYC_WRITE_GAS_MIN and AYC_WRITE_GAS_MAX.
definition MV_VENUE_READ_GAS_MIN_CVL() returns mathint = 50000;
definition MV_VENUE_READ_GAS_MAX_CVL() returns mathint = 1200000;
definition MV_VENUE_WRITE_GAS_MIN_CVL() returns mathint = 150000;
definition MV_VENUE_WRITE_GAS_MAX_CVL() returns mathint = 3000000;

// listAdapter writes a venue's caps whole at its listing and stepAdapterCap rewrites them, each only past
// _requireGasCaps, while the venue stays on the list.
function requireMvVenueReadGasAsListed(address venue) {
    require(currentContract.ayc.params[venue].readGas >= MV_VENUE_READ_GAS_MIN_CVL()
        && currentContract.ayc.params[venue].readGas <= MV_VENUE_READ_GAS_MAX_CVL(),
        "SAFE: listAdapter and stepAdapterCap write a listed venue's read gas only past _requireGasCaps");
}

function requireMvVenueGasCapsAsListed(address venue) {
    requireMvVenueReadGasAsListed(venue);
    require(currentContract.ayc.params[venue].writeGas >= MV_VENUE_WRITE_GAS_MIN_CVL()
        && currentContract.ayc.params[venue].writeGas <= MV_VENUE_WRITE_GAS_MAX_CVL(),
        "SAFE: listAdapter and stepAdapterCap write a listed venue's write gas only past _requireGasCaps");
}
