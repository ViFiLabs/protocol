// The helper functions of the VifiUSDC LinkedMetaVifi properties spec, which imports this file.

// The next epoch, wrapped at the uint64 ceiling the vault never moves past.
function umEpochAfter(uint64 ep) returns uint64 {
    return require_uint64((to_mathint(ep) + 1) % 2^64);
}

// The paid records of epoch ep and the next, the two a funding pass can reach.
function umPaidAtAndAfter(uint64 ep) returns mathint {
    return ghostVuEpochPaid256[ep] + ghostVuEpochPaid256[umEpochAfter(ep)];
}

// SCOPE: a start inside a core door's callback, the core's guard held
function umStartInsideACoreDoor() {
    ghostReentrancyGuardTransientValue[_MetaVifi][REENTRANCY_GUARD_TRANSIENT_SLOT()] = true;
}
