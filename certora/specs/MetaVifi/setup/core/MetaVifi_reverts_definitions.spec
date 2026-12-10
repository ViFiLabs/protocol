// The helper functions of the MetaVifi reverts spec, which imports this file.

// SCOPE: a start inside a core function's callback, the core's guard held
function mvStartInsideACoreDoor() {
    ghostReentrancyGuardTransientValue[_MetaVifi][REENTRANCY_GUARD_TRANSIENT_SLOT()] = true;
}

// Whether the governance lets the caller run the core function with this selector at once.
function mvGovernanceAllows(address caller, uint32 selector) returns bool {
    return VIFI_GOVERNANCE_ALLOWS(caller, _MetaVifi, to_bytes4(selector));
}

// Whether the whole protocol, or the registered currency the id names, is paused at the call.
definition MV_PAUSED_AT(env e, bytes32 id) returns bool =
    to_mathint(e.block.timestamp) < ghostMvPausedUntil256
    || (id != to_bytes32(0) && VALID_CURRENCY(id) && to_mathint(e.block.timestamp) < ghostMvOnePausedUntilOf256);

// Whether the whole protocol is paused at the call.
definition MV_PROTOCOL_PAUSED_AT(env e) returns bool = to_mathint(e.block.timestamp) < ghostMvPausedUntil256;

// Whether the id names the registered currency and that currency is terminated.
definition MV_TERMINATED(bytes32 id) returns bool = VALID_CURRENCY(id) && ghostMvOneCurrencyTerminated;

// Whether the id names the registered currency and that currency is still live.
definition MV_LIVE(bytes32 id) returns bool = VALID_CURRENCY(id) && !ghostMvOneCurrencyTerminated;

// Whether the PoolManager the core names holds no open lock at the call.
function mvOutsideALock() returns bool {
    address pm = _MetaVifi.poolManager();
    return !ghostPoolManagerUnlocked[pm];
}

// The spend an Allocator's defend is charged against: the window's, or zero once the window ran out.
function mvDefendSpentAt(env e) returns mathint {
    if (to_mathint(e.block.timestamp) >= ghostMvOneDefendWindowStartOf256 + _MetaVifi.defendWindow(e)) {
        return 0;
    }
    return ghostMvOneDefendSpentOf256;
}

// The registered currency's defend cap: its four dollar books times the cap's basis points.
function mvDefendCap(env e) returns mathint {
    return (ghostMvOneCurrencySU256 + ghostMvOneCurrencyQU256 + ghostMvOneCurrencyBU256 + ghostMvOneCurrencyHU256)
        * _MetaVifi.defendCapBps(e) / BPS_MV_CVL();
}
