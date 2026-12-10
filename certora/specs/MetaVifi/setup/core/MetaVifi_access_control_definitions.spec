// The helper functions of the MetaVifi access control spec, which imports this file.

// Whether the governance lets the caller run the core function with this selector at once.
function mvGovernanceAllows(address caller, uint32 selector) returns bool {
    return VIFI_GOVERNANCE_ALLOWS(caller, _MetaVifi, to_bytes4(selector));
}
