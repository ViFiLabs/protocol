// Who may change the vault's fees and timing, pay a claim, queue shares, set operators or lower a balance. Own file: its own definitions.

import "../VifiUSDC_state/VifiUSDC_valid_state.spec";
import "../setup/core/VifiUSDC_solo.spec";
import "../setup/core/VifiUSDC_access_control_definitions.spec";

// The scene's neighbour models, bound at every setup.
override function setupVifiUSDCModels() {
    setupVifiUSDCNeighbours();
}

// The keeper's mark moves the core's marks, which the core model redraws.
override function onMarkVifiKeeperCVL(env e) {
    mvMarkYieldEffectCVL();
}

// VU-AC-01: outside an upgrade, the entry fee changes only in a call the governance allows.
rule acVuOnlyTheGovernanceChangesTheEntryFee(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } {
    env eFunc;
    SETUP_VU(e, eFunc);

    bool allowed = vuGovernanceAllows(e.msg.sender, f.selector);
    mathint feeBefore = ghostVuEntryFeeBps16;

    f(eFunc, args);

    assert(ghostVuEntryFeeBps16 != feeBefore => allowed, "only a caller the governance allows sets the entry fee");
}

// VU-AC-02: outside an upgrade, the exit fee changes only in a call the governance allows.
rule acVuOnlyTheGovernanceChangesTheExitFee(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } {
    env eFunc;
    SETUP_VU(e, eFunc);

    bool allowed = vuGovernanceAllows(e.msg.sender, f.selector);
    mathint feeBefore = ghostVuExitFeeBps16;

    f(eFunc, args);

    assert(ghostVuExitFeeBps16 != feeBefore => allowed, "only a caller the governance allows sets the exit fee");
}

// VU-AC-03: outside an upgrade, the management fee changes only in a call the governance allows.
rule acVuOnlyTheGovernanceChangesTheManagementFee(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } {
    env eFunc;
    SETUP_VU(e, eFunc);

    bool allowed = vuGovernanceAllows(e.msg.sender, f.selector);
    mathint feeBefore = ghostVuMgmtFeeBps16;

    f(eFunc, args);

    assert(ghostVuMgmtFeeBps16 != feeBefore => allowed,
        "only a caller the governance allows sets the management fee");
}

// VU-AC-04: outside an upgrade, the performance fee changes only in a call the governance allows.
rule acVuOnlyTheGovernanceChangesThePerformanceFee(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } {
    env eFunc;
    SETUP_VU(e, eFunc);

    bool allowed = vuGovernanceAllows(e.msg.sender, f.selector);
    mathint feeBefore = ghostVuPerfFeeBps16;

    f(eFunc, args);

    assert(ghostVuPerfFeeBps16 != feeBefore => allowed,
        "only a caller the governance allows sets the performance fee");
}

// VU-AC-05: outside an upgrade, the cooldown changes only in a call the governance allows.
rule acVuOnlyTheGovernanceChangesTheCooldown(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } {
    env eFunc;
    SETUP_VU(e, eFunc);

    bool allowed = vuGovernanceAllows(e.msg.sender, f.selector);
    mathint cooldownBefore = ghostVuCooldown64;

    f(eFunc, args);

    assert(ghostVuCooldown64 != cooldownBefore => allowed, "only a caller the governance allows sets the cooldown");
}

// VU-AC-06: outside an upgrade, the epoch length changes only in a call the governance allows.
rule acVuOnlyTheGovernanceChangesTheEpochLength(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } {
    env eFunc;
    SETUP_VU(e, eFunc);

    bool allowed = vuGovernanceAllows(e.msg.sender, f.selector);
    mathint lengthBefore = ghostVuEpochLength64;

    f(eFunc, args);

    assert(ghostVuEpochLength64 != lengthBefore => allowed,
        "only a caller the governance allows sets the epoch length");
}

// VU-AC-07: outside an upgrade, a user's claim is paid out only in a call by them or their operator.
rule acVuOnlyTheControllerOrItsOperatorIsPaidItsClaim(env e, method f, calldataarg args, uint64 ep, address c)
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } {
    env eFunc;
    SETUP_VU(e, eFunc);

    bool authorized = e.msg.sender == c || ghostVuOperators[c][e.msg.sender];
    mathint claimedBefore = ghostVuClaimed256[ep][c];
    mathint paidOutBefore = ghostVuEpochDelivered256[ep];

    f(eFunc, args);

    assert(ghostVuClaimed256[ep][c] > claimedBefore && ghostVuEpochDelivered256[ep] > paidOutBefore => authorized,
        "only a controller or its operator has the controller's claim paid out");
}

// VU-AC-08: outside an upgrade, only an owner or their operator can put the owner's shares into a redemption request.
rule acVuOnlyTheOwnerOrItsOperatorEscrowsItsShares(env e, method f, calldataarg args, uint64 ep, address o)
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } {
    env eFunc;
    SETUP_VU(e, eFunc);

    bool authorized = e.msg.sender == o || ghostVuOperators[o][e.msg.sender];
    mathint batchBefore = ghostVuEpochSharesRequested256[ep];
    mathint heldBefore = ghostERC20Balances128[_VifiUSDC][o];

    f(eFunc, args);

    assert(ghostVuEpochSharesRequested256[ep] > batchBefore && ghostERC20Balances128[_VifiUSDC][o] < heldBefore
        => authorized, "only an owner or its operator puts its shares up for redemption");
}

// VU-AC-09: outside an upgrade, a user's operator approvals change only in a call by that user.
rule acVuOnlyAControllerSetsItsOwnOperators(env e, method f, calldataarg args, address c, address o)
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } {
    env eFunc;
    SETUP_VU(e, eFunc);

    bool approvedBefore = ghostVuOperators[c][o];

    f(eFunc, args);

    assert(ghostVuOperators[c][o] != approvedBefore => e.msg.sender == c, "only a controller names its own operators");
}

// VU-AC-10: ⭐ outside an upgrade, escrow aside, only a holder, its approved spender or its operator lowers its shares.
rule acVuOnlyTheHolderOrItsDelegatesLowerItsShares(env e, method f, calldataarg args, address u)
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } {
    env eFunc;
    SETUP_VU(e, eFunc);
    require(u != _VifiUSDC, "SCOPE: the vault's own escrow burns at pricing, VU-ST-02 carries it");

    bool stranger = e.msg.sender != u && ghostERC20Allowances256[_VifiUSDC][u][e.msg.sender] == 0
        && !ghostVuOperators[u][e.msg.sender];
    mathint heldBefore = ghostERC20Balances128[_VifiUSDC][u];

    f(eFunc, args);

    assert(stranger => ghostERC20Balances128[_VifiUSDC][u] >= heldBefore,
        "no stranger lowers a holder's share balance");
}
