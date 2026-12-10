// In a fresh window, with the band within the move budget, poke never refuses an in-band print. Own file: by topic only.

import "OracleGate_valid_state.spec";
import "setup/OracleGate_solo.spec";
import "setup/OracleGate_properties_definitions.spec";

// The pins on this scene's models; an override binds only in the spec a conf verifies.
override function setupOracleGateModels() {
    setupOracleGateNeighbours();
}

// --- high_level ---

// OG-HL-28a: in a fresh window, with the band within the move budget, poke never refuses an in-band print
// for the budget.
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
