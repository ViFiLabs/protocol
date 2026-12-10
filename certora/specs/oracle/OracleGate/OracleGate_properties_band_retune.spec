// A print turned down for lying outside the band can be accepted after a retune widens it. Own file: by topic only.

import "OracleGate_valid_state.spec";
import "setup/OracleGate_solo.spec";
import "setup/OracleGate_properties_definitions.spec";

// The pins on this scene's models; an override binds only in the spec a conf verifies.
override function setupOracleGateModels() {
    setupOracleGateNeighbours();
}

// OG-RC-13: a print turned down as outside the band can be accepted by a later poke once a retune widens it.
rule rcOgARetuneCanLetAPrintOutsideTheBandIn(env e1, env e2, DataTypes.OracleGuardParams limits) {
    setupOracleGateValidState(e1);
    require(e2.block.timestamp >= e1.block.timestamp, "SCOPE: the second poke runs no earlier than the first");
    mathint printRate = ogPrintRate();

    bool accepted1; uint256 rate1; DataTypes.RejectReason reason1;
    accepted1, rate1, reason1 = _OracleGate.poke(e1, ghostOgCurrencyId);

    _OracleGate.setGuard(e1, ghostOgCurrencyId, limits);

    bool accepted2; uint256 rate2; DataTypes.RejectReason reason2;
    accepted2, rate2, reason2 = _OracleGate.poke(e2, ghostOgCurrencyId);

    satisfy(reason1 == DataTypes.RejectReason.DEVIATION && accepted2 && to_mathint(rate2) == printRate,
        "a widened band can let a refused print in");
}
