// Under a pause or a frozen venue, which calls still go through, and what an unallowed caller cannot do. Own file: its own definitions.

import "../VifiUSDC_state/VifiUSDC_valid_state.spec";
import "../setup/core/VifiUSDC_solo.spec";
import "../setup/core/VifiUSDC_reverts_definitions.spec";
import "../setup/core/VifiUSDC_access_control_families_definitions.spec";

// The scene's neighbour models, bound at every setup.
override function setupVifiUSDCModels() {
    setupVifiUSDCNeighbours();
}

// The keeper's mark moves the core's marks, which the core model redraws.
override function onMarkVifiKeeperCVL(env e) {
    mvMarkYieldEffectCVL();
}

// --- access_control ---

// VU-AC-11: under the protocol pause, only transfers, approvals, operators, dust, rolls and settings go through.
// NOTE: Any other function must refuse: deposit, mint, redemption request, pricing, funding, redemption and withdrawal.
// The settings are the governance's fee change and retiming.
rule acVuWhileThePauseHoldsOnlyTheExemptDoorsComplete(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } {
    setupVifiUSDCValidState(e);

    bool paused = VU_PROTOCOL_PAUSED(e);

    f@withrevert(e, args);
    bool completed = !lastReverted;

    assert(paused && completed => VU_PAUSE_EXEMPT_DOOR(f), "a call that completes under the pause is an exempt one");
}

// VU-AC-12: a caller the governance does not allow completes no fee change, retiming or other gated call.
// NOTE: The gated functions are every function the open list leaves out, today the fee change and the retiming.
rule acVuACallerTheGovernanceRefusesCompletesOnlyAnUngatedDoor(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } {
    setupVifiUSDCValidState(e);

    bool notAllowed = !vuGovernanceAllows(e.msg.sender, f.selector);

    f@withrevert(e, args);
    bool completed = !lastReverted;

    assert(notAllowed && completed => VU_UNGATED_DOOR(f), "a refused caller completes only open functions");
}

// VU-AC-13: while a venue is frozen, no call sells shares or prices an epoch.
rule acVuWhileAVenueIsFrozenNoCallSellsSharesOrPricesAnEpoch(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } {
    setupVifiUSDCValidState(e);

    bool frozen = ghostMvCvlAycFrozenHeld256 != 0;
    mathint supplyBefore = ghostERC20TotalSupply256[_VifiUSDC];
    uint64 settlement = require_uint64(ghostVuSettlementEpoch64);
    bool pricedBefore = ghostVuEpochFulfilled[settlement];

    f(e, args);

    assert(frozen => ghostERC20TotalSupply256[_VifiUSDC] <= supplyBefore
        && (ghostVuEpochFulfilled[settlement] => pricedBefore), "a frozen venue lets no call sell shares or price");
}

// --- reachability ---

// VU-RC-35: while the protocol is paused, a user can still set an operator.
rule rcVuWhilePausedAUserCanStillSetAnOperator(env e, address operator, bool approved) {
    setupVifiUSDCValidState(e);

    setOperator(e, operator, approved);

    satisfy(VU_PROTOCOL_PAUSED(e), "an operator setting goes through under the pause");
}

// VU-RC-36: a caller with no governance permission can still roll the open epoch.
rule rcVuACallerTheGovernanceRefusesCanStillRollTheOpenEpoch(env e) {
    setupVifiUSDCValidState(e);

    bool notAllowed = !vuGovernanceAllows(e.msg.sender, sig:rollOpenEpoch().selector);

    rollOpenEpoch(e);

    satisfy(notAllowed, "an epoch roll goes through for a caller the governance refuses");
}

// VU-RC-37: while a venue is frozen, a holder can still transfer shares.
rule rcVuWhileAVenueIsFrozenAHolderCanStillTransferShares(env e, address to, uint256 amount) {
    setupVifiUSDCValidState(e);

    bool frozen = ghostMvCvlAycFrozenHeld256 != 0;

    transfer(e, to, amount);

    satisfy(frozen && amount > 0, "a share transfer goes through while a venue is frozen");
}

