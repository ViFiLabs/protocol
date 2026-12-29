// The helper functions of the MetaVifi reverts specs, which import this file, and the named conditions several
// files read: the excess headroom conversion's (MV-HL-64 and its revert rules) and the venue cap step's (MV-RV-136
// and its revert rules).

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

// The conditions an excess headroom conversion needs, one per refusal, for MV-HL-64 and its revert rules. The
// reserve ratio cap rrMax comes in as an argument: the high level scene reads it envfree, the reverts scene with env.

// The scene's currency is live, not terminated.
definition CONVERT_CURRENCY_LIVE_MV() returns bool = !ghostMvOneCurrencyTerminated;

// The call carries no ether.
definition CONVERT_NO_ETHER_MV(env e) returns bool = e.msg.value == 0;

// The core's transient lock is open: no core door is running.
function convertLockOpenMV() returns bool {
    return !_MetaVifi.entered();
}

// The escrow the cap keeps: rrMax times the RT supply in dollars, floored, then rounded up.
function convertRetainedMV(mathint rrMax) returns mathint {
    mathint redemptionUsd = ghostERC20TotalSupply256[ghostMvOneCurrencyRt] / USDC_TO_WAD_MV_CVL();
    return (rrMax * redemptionUsd + WAD_MV_CVL() - 1) / WAD_MV_CVL();
}

// What the cap keeps fits in 256 bits.
function convertRetainedFitsMV(mathint rrMax) returns bool {
    return convertRetainedMV(rrMax) <= max_uint256;
}

// The escrow sits above what the cap keeps.
function convertEscrowPastTheCapMV(mathint rrMax) returns bool {
    return ghostMvOneCurrencySU256 > convertRetainedMV(rrMax);
}

// The escrow sits above what the cap keeps, and what it keeps fits in 256 bits.
function convertEscrowAboveTheCapMV(mathint rrMax) returns bool {
    return convertRetainedFitsMV(rrMax) && convertEscrowPastTheCapMV(rrMax);
}

// The hub plus the excess it takes fits in 256 bits.
function convertHubTakesTheExcessInRangeMV(mathint rrMax) returns bool {
    return ghostMvOneCurrencyHU256 + ghostMvOneCurrencySU256 - convertRetainedMV(rrMax) <= max_uint256;
}

// The conditions a venue cap step needs, one per refusal, for MV-RV-136 and its revert rules.

// The governance lets the caller step a venue's cap at once.
function stepCapCallerAllowedMV(env e) returns bool {
    return mvGovernanceAllows(e.msg.sender, sig:stepAdapterCap(address, uint256, uint256, uint256).selector);
}

// The call carries no ether.
definition STEP_CAP_NO_ETHER_MV(env e) returns bool = e.msg.value == 0;

// The venue is listed.
definition STEP_CAP_VENUE_LISTED_MV(address venue) returns bool = ghostMvAycListed[venue];
