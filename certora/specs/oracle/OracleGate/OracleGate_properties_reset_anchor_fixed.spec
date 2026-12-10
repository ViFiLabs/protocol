// The Curator's reset can have the gate serve, fresh, a print with a proof past its served rate's band cap. Own file: by topic only.

import "OracleGate_valid_state.spec";
import "setup/OracleGate_solo.spec";
import "setup/OracleGate_properties_definitions.spec";

// The band cap on the fixed gate, where a waiting print goes live at its deadline and the Curator can reset the anchor.

// The pins on this scene's models; an override binds only in the spec a conf verifies.
override function setupOracleGateModels() {
    setupOracleGateNeighbours();
}

// --- reachability ---

// OG-RC-20: the Curator's reset can have the gate serve, fresh, a proven print past its served rate's band cap.
// NOTE: From a start where no print waits; the served rate is read again once the reset's delay has passed.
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

