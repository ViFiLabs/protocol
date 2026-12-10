// The definitions and helper functions of the VifiUSDC reverts spec, which imports this file.

// Whether the protocol wide pause the vault reads from the core holds at this call.
definition VU_PROTOCOL_PAUSED(env e) returns bool = to_mathint(e.block.timestamp) < ghostMvCvlPausedUntil256;

// Whether the governance lets the caller run the vault function with this selector at once.
function vuGovernanceAllows(address caller, uint32 selector) returns bool {
    return VIFI_GOVERNANCE_ALLOWS(caller, _VifiUSDC, to_bytes4(selector));
}
