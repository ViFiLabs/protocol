// A print more than the widest band from the served rate can be accepted after a guard retune. Own file: by topic only.

import "OracleGate_valid_state.spec";
import "setup/OracleGate_solo.spec";
import "setup/OracleGate_properties_definitions.spec";

// The pins on this scene's models; an override binds only in the spec a conf verifies.
override function setupOracleGateModels() {
    setupOracleGateNeighbours();
}

// OG-RC-16: a print more than BAND_BPS_MAX from the served rate can be accepted by a later poke after a retune.
rule rcOgAPrintPastTheBandCapCanBeAcceptedAfterARetune(env e1, env e2, DataTypes.OracleGuardParams limits) {
    setupOracleGateValidState(e1);
    require(e2.block.timestamp >= e1.block.timestamp, "SCOPE: the second poke runs no earlier than the first");
    mathint printRate = ogPrintRate();

    bool accepted1; uint256 rate1; DataTypes.RejectReason reason1;
    accepted1, rate1, reason1 = _OracleGate.poke(e1, ghostOgCurrencyId);

    _OracleGate.setGuard(e1, ghostOgCurrencyId, limits);

    // The step is measured from the rate served when the second poke runs, the rate that poke judges the print by.
    mathint anchor = _OracleGate.rate(e2, ghostOgCurrencyId);
    mathint deviation = printRate > anchor ? printRate - anchor : anchor - printRate;

    bool accepted2; uint256 rate2; DataTypes.RejectReason reason2;
    accepted2, rate2, reason2 = _OracleGate.poke(e2, ghostOgCurrencyId);

    satisfy(reason1 == DataTypes.RejectReason.DEVIATION && accepted2 && to_mathint(rate2) == printRate
        && deviation > anchor * _OracleGate.BAND_BPS_MAX() / BPS_OG_CVL(),
        "a print past the band cap gets in after a retune");
}
