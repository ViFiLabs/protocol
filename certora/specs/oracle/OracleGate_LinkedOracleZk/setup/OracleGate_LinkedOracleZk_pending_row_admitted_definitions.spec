// The gate's pending row as poke and resetAnchor write it and _clearPending clears it, which the admitted run files
// of the retired-epoch rule and its reach import.

// OracleGate's ACTIVATION_DELAY, the wait before a pending print goes live, in seconds.
definition ACTIVATION_DELAY_GZ_CVL() returns mathint = 3600;

// The pinned currency's pending print as its writers leave it, and a cleared row as _clearPending leaves it.
function requireGzPendingRowAsWritten(env e) {
    require(ghostOgPendingRate128 != 0 => ghostOgPendingPublishedAt64 != 0,
        "SAFE: OracleZk's publishRate refuses a zero signed time, and poke and resetAnchor copy it from latestPrint");
    require(ghostOgPendingRate128 != 0 => ghostOgPendingPublishedAt64 <= e.block.timestamp,
        "SAFE: OracleZk's publishRate refuses a signed time after its own block");
    require(ghostOgPendingRate128 != 0 => ghostOgPendingPublishedAt64 > ghostOgAcceptedPublishedAt64,
        "SAFE: poke and resetAnchor take a print signed after _lastAcceptedPublishedAt; _activate clears the row");
    require(ghostOgPendingRate128 != 0
        => ghostOgAcceptedRate128 != 0 && ghostOgPendingDeadline64 <= e.block.timestamp + ACTIVATION_DELAY_GZ_CVL(),
        "SAFE: poke and resetAnchor write a pending print on a registered currency, due ACTIVATION_DELAY after");
    require(ghostOgPendingRate128 == 0 => ghostOgPendingPublishedAt64 == 0 && ghostOgPendingDeadline64 == 0,
        "SAFE: registerCurrency and _clearPending zero the pending row whole");
}
