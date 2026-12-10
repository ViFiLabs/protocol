// The helper functions of the OracleGate properties spec, which imports this file.

// The print the gate's own OracleZk serves for the pinned currency; no door of the gate writes it.
function ogPrintRate() returns mathint {
    return ghostOzCvlPrintRate256[_OracleGate.zk()][ghostOgCurrencyId];
}

function ogPrintPublishedAt() returns mathint {
    return ghostOzCvlPrintPublishedAt64[_OracleGate.zk()][ghostOgCurrencyId];
}

// Whether the governance lets the caller run the door with this selector on the gate, the question
// _onlyGovernance asks.
function ogGovernanceAllows(address caller, uint32 selector) returns bool {
    return VIFI_GOVERNANCE_ALLOWS(caller, _OracleGate, to_bytes4(selector));
}

// Whether a guard lies inside every compiled range and goes stale only after its maximum print age.
function ogGuardWithinCaps(mathint band, mathint move, mathint tauO, mathint tauM, mathint tauStale) returns bool {
    return band >= _OracleGate.BAND_BPS_MIN() && band <= _OracleGate.BAND_BPS_MAX()
        && move >= _OracleGate.MOVE_BPS_MIN() && move <= _OracleGate.MOVE_BPS_MAX()
        && tauO >= _OracleGate.TAU_O_MIN() && tauO <= _OracleGate.TAU_O_MAX()
        && tauM >= _OracleGate.TAU_M_MIN() && tauM <= _OracleGate.TAU_M_MAX()
        && tauStale >= _OracleGate.TAU_STALE_MIN() && tauStale <= _OracleGate.TAU_STALE_MAX()
        && tauStale > tauO;
}
