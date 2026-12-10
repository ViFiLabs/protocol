// The fix's termination gate on a free answer that never reverts, for the runners that re-read the vault's limit
// views: on a valid state the gate reverts only by the gas of a long currency list, which the prover does not model.

// Whether a live currency holds the core's termination gate shut.
persistent ghost bool ghostVuTgTerminationPending;
