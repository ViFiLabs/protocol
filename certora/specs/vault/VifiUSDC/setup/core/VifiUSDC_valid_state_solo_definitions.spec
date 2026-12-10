// The helper functions of the VifiUSDC valid state solo spec, which imports this file.

function requireVifiUSDCSoloInvariants(env e) {
    requireInvariant reservationIsWhatOpenEpochsHoldFunded(e);
}
