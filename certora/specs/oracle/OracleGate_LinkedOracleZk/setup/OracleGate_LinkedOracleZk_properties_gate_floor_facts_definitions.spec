// The gate's four proved facts as the gate floor's twins read them in the joint scene: the band within the move budget,
// and a waiting print signed after the live one, due after it and held only by a registered currency.

// The gate's state as its proved invariants leave it, read on the ghosts this scene mirrors.
function requireTheGatesFourFactsGZ() {
    require(ghostOgAcceptedRate128 != 0 => ghostOgGuardBandBps64 <= ghostOgGuardMoveBudgetBps64,
        "PROVED: registeredBandWithinMoveBudget (OracleGate)");
    require(ghostOgPendingRate128 != 0 => ghostOgPendingPublishedAt64 > ghostOgAcceptedPublishedAt64,
        "PROVED: pendingPrintSignedAfterTheLiveOneAcrossOracleZk (OracleGate_LinkedOracleZk)");
    require(ghostOgPendingRate128 != 0 => ghostOgPendingDeadline64 > ghostOgAcceptedAt64,
        "PROVED: pendingDeadlineAfterTheLiveClock (OracleGate)");
    require(ghostOgAcceptedRate128 == 0 => ghostOgPendingRate128 == 0,
        "PROVED: unregisteredCurrencyHoldsNoPendingPrint (OracleGate)");
}
