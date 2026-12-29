// The helper functions of the VifiUSDC LinkedMetaVifi properties deposit spec, which imports this file.

// SCOPE: a start inside a core door's callback, the core's guard held
function umStartInsideACoreDoor() {
    ghostReentrancyGuardTransientValue[_MetaVifi][REENTRANCY_GUARD_TRANSIENT_SLOT()] = true;
}
