// The definitions and helper functions of the VifiUSDC reachability spec, which imports this file.

// Whether the governance lets the caller run the vault function with this selector at once.
function vuGovernanceAllows(address caller, uint32 selector) returns bool {
    return VIFI_GOVERNANCE_ALLOWS(caller, _VifiUSDC, to_bytes4(selector));
}

// Whether the core's drawable float covers its reservation, the condition under which the vault lets claims through.
definition VU_FLOAT_COVERS_THE_RESERVATION() returns bool = MV_CVL_MAX_DRAW() >= ghostMvCvlAResU256;
