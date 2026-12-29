// In a fresh window, with the band within the move budget, poke never refuses an in-band print; a reset can serve a print past the band cap. Own file: by topic only.

import "OracleGate_valid_state.spec";
import "setup/OracleGate_solo.spec";
import "setup/OracleGate_properties_definitions.spec";

// The pins on this scene's models; an override binds only in the spec a conf verifies.
override function setupOracleGateModels() {
    setupOracleGateNeighbours();
}

// --- high_level ---

// OG-HL-28a: in a fresh window, poke never refuses an in-band print for the budget.
// NOTE: The band never exceeds the move budget, which is proved apart.
rule hlOgAnInBandPrintInAFreshWindowIsNeverRefusedForTheBudgetUnderTheSettersLaw(env e) {
    setupOracleGateValidState(e);
    require(ghostOgAcceptedRate128 != 0 => ghostOgGuardBandBps64 <= ghostOgGuardMoveBudgetBps64,
        "PROVED: registeredBandWithinMoveBudget");
    require(to_mathint(e.block.timestamp) >= ghostOgWindowEnd64, "SCOPE: a fresh window, nothing spent in it yet");

    mathint printRate = ogPrintRate();
    mathint acceptedRate = ghostOgAcceptedRate128;
    mathint deviation = printRate > acceptedRate ? printRate - acceptedRate : acceptedRate - printRate;
    bool inBand = deviation * 10000 <= acceptedRate * ghostOgGuardBandBps64;

    bool accepted; uint256 newRate; DataTypes.RejectReason reason;
    accepted, newRate, reason = _OracleGate.poke(e, ghostOgCurrencyId);

    assert(inBand => reason != DataTypes.RejectReason.MOVE_BUDGET,
        "a print inside the band is not turned down for budget in a new window");
}

// --- reachability ---

// The band cap on the fixed gate, where a waiting print goes live at its deadline and the Curator can reset the anchor.

// OG-RC-20: after a Curator reset, the gate can serve a proven print beyond the band cap.
// NOTE: From a start where no print waits; the served rate is read again once the reset's delay has passed.
// NOTE: The print is fresh when served, and the cap is taken around the rate served before.
rule rcOgAResetCanServeAProvenPrintPastTheBandCapWithTheCurrencyFresh(env e1, env e2, uint256 minPrint,
    uint256 maxPrint) {
    setupOracleGateValidState(e1);
    require(!_OracleGate.isPending(e1, ghostOgCurrencyId), "SCOPE: no print waits, as at registration");
    mathint printRate = ogPrintRate();
    mathint servedBefore = _OracleGate.rate(e1, ghostOgCurrencyId);
    mathint deviation = printRate > servedBefore ? printRate - servedBefore : servedBefore - printRate;

    _OracleGate.resetAnchor(e1, ghostOgCurrencyId, minPrint, maxPrint);

    mathint served = _OracleGate.rate(e2, ghostOgCurrencyId);
    bool stale = _OracleGate.isStale(e2, ghostOgCurrencyId);

    satisfy(served == printRate && !stale && deviation > servedBefore * _OracleGate.BAND_BPS_MAX() / BPS_OG_CVL(),
        "a reset serves a proven print past the band cap, fresh");
}
