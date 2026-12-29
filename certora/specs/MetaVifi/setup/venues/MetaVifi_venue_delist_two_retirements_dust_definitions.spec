// The starting state of the two retirements' dust rules: two listed venues that read zero and keep their basis.

// The rounding reserve's ceiling, raw USDC units: four venues at a rounding bound of 1, less the dust of 1.
definition MV_DUST_RESERVE_MAX_CVL() returns mathint = 3;

// Both stand-ins answer a zero value and still report the basis of their deposits.
function mvBothVenuesReadZeroWithABasis() returns bool {
    uint256 sA = _AycVenueA.stateCount();
    uint256 sB = _AycVenueB.stateCount();
    return !_AycVenueA.refusesValuationAt(sA) && _AycVenueA.valuationAt(sA) == 0
        && !_AycVenueA.refusesPrincipalAt(sA) && _AycVenueA.principalAt(sA) > 0
        && !_AycVenueB.refusesValuationAt(sB) && _AycVenueB.valuationAt(sB) == 0
        && !_AycVenueB.refusesPrincipalAt(sB) && _AycVenueB.principalAt(sB) > 0;
}

// Two retirable venues under a reserve as deployIdle writes it.
function setupMvTwoRetirementsDust(env e) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();
    require(mvBothVenuesReadZeroWithABasis(), "SCOPE: the case, both venues read zero and keep their basis");
    require(currentContract.ayc.roundingReserve <= MV_DUST_RESERVE_MAX_CVL(),
        "SAFE: deployIdle sets the reserve only to the funded bounds' sum less the dust: four bounds of 1, less 1");
}
