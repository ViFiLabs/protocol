// The helper functions of the VifiUSDC access control spec, which imports this file.

// Whether the governance lets the caller run the vault function with this selector at once.
function vuGovernanceAllows(address caller, uint32 selector) returns bool {
    return VIFI_GOVERNANCE_ALLOWS(caller, _VifiUSDC, to_bytes4(selector));
}
