// listAdapter's constants and its gas-fit sum for two venues, which the admitted definitions of the venue scenes
// import. Each is the code's own (src/lib/AycLib.sol, src/MetaVifi.sol), restated as a definition.

// AycLib's AYC_MAX_AGE_MIN and AYC_MAX_AGE_MAX, the price age a listing admits, in seconds.
definition AYC_MAX_AGE_MIN_CVL() returns mathint = 86400;
definition AYC_MAX_AGE_MAX_CVL() returns mathint = 2592000;

// MetaVifi's MAX_PAUSE_DURATION, the longest pause, the bound MetaVifi's constructor holds pauseMax under.
definition MAX_PAUSE_DURATION_CVL() returns mathint = 604800;

// AYC_ROUNDING_UNIT, the most raw USDC a venue's quote may lose to rounding; AYC_MAX_VENUES, the venue limit.
definition AYC_ROUNDING_UNIT_CVL() returns mathint = 1;
definition AYC_MAX_VENUES_CVL() returns mathint = 4;

// AycLib._withReserve: the gas a path holds to forward x, each call keeping 1/64 back, rounded up.
definition AYC_WITH_RESERVE_CVL(mathint x) returns mathint = (x * 64 + 62) / 63;

// AycLib._withFrames through the mark's eight frames and the relay's three.
definition AYC_WITH_MARK_FRAMES_CVL(mathint x) returns mathint =
    AYC_WITH_RESERVE_CVL(AYC_WITH_RESERVE_CVL(AYC_WITH_RESERVE_CVL(AYC_WITH_RESERVE_CVL(
        AYC_WITH_RESERVE_CVL(AYC_WITH_RESERVE_CVL(AYC_WITH_RESERVE_CVL(AYC_WITH_RESERVE_CVL(x))))))));
definition AYC_WITH_RELAY_FRAMES_CVL(mathint x) returns mathint =
    AYC_WITH_RESERVE_CVL(AYC_WITH_RESERVE_CVL(AYC_WITH_RESERVE_CVL(x)));

// AycLib._neededGas over two venues of read caps ra and rb, none doubled (_gasTotals, _addVenue):
// overhead 150,000 + 40,000 a venue; two passes of three reads before the mark and two after; the mark's four reads.
definition AYC_AT_THE_FLOOR_CVL(mathint ra, mathint rb) returns mathint =
    6 * (ra + rb) + 230000 + AYC_WITH_MARK_FRAMES_CVL(AYC_WITH_RESERVE_CVL(4 * (ra + rb)) + 230000);
definition AYC_IN_ALL_CVL(mathint ra, mathint rb) returns mathint = 16 * (ra + rb) + 230000;
definition AYC_NEEDED_GAS_CVL(mathint ra, mathint rb) returns mathint =
    AYC_WITH_RELAY_FRAMES_CVL(AYC_AT_THE_FLOOR_CVL(ra, rb) > AYC_IN_ALL_CVL(ra, rb)
        ? AYC_AT_THE_FLOOR_CVL(ra, rb) : AYC_IN_ALL_CVL(ra, rb));

// AycLib's AYC_TX_GAS_CAP, the transaction's gas the fit is held to.
definition AYC_TX_GAS_CAP_CVL() returns mathint = 16777216;
