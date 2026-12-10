// How the moves spent in a window grow, reset and clear, never past the window's move budget. Own file: by topic only.

import "OracleGate_valid_state_band_within_budget.spec";
import "OracleGate_valid_state_pending_order.spec";
import "setup/OracleGate_fixed_row_definitions.spec";
import "setup/OracleGate_fixed_row_twins_definitions.spec";

// The pins on this scene's models; an override binds only in the spec a conf verifies.
override function setupOracleGateModels() {
    setupOracleGateNeighbours();
}

// --- variable_transitions ---

// OG-VT-10a: only poke, a rebind's refund or a reset changes the spent moves; any other change clears them.
rule vtOgSpentMovesMoveOnlyThroughPokeARebindOrAReset(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_OG(f) } {
    env eFunc;
    requireSameEnv(e, eFunc);
    setupOracleGateFixedValidState(e);

    mathint spentBefore = ghostOgMoveAccumBps64;

    f(eFunc, args);

    mathint spentAfter = ghostOgMoveAccumBps64;

    assert(spentAfter != spentBefore => OG_ACTIVATING_DOOR(f) || spentAfter == 0,
        "only poke, a rebind or a reset moves the spent moves, any other change clears them");
}

// --- state_transitions ---

// OG-ST-07a: a print charged to wait never overspends its window's move budget.
rule stOgAChargedPrintStaysInsideTheMoveBudget(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_OG(f) } {
    setupOracleGateFixedValidState(e);

    mathint pendingRateBefore = ghostOgPendingRate128;
    mathint pendingPublishedBefore = ghostOgPendingPublishedAt64;

    f(e, args);

    bool charged = ogSetToWaitCVL(pendingRateBefore, pendingPublishedBefore)
        && f.selector != sig:resetAnchor(bytes32, uint256, uint256).selector;

    assert(charged => ghostOgMoveAccumBps64 <= ghostOgGuardMoveBudgetBps64,
        "a print charged to wait keeps the window's spent moves within the budget");
}

// OG-ST-08a: the spent moves grow only with a print charged to wait, or a reset holding the window's budget.
rule stOgSpentMovesGrowOnlyWithAChargedPrint(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_OG(f) } {
    setupOracleGateFixedValidState(e);

    mathint spentBefore = ghostOgMoveAccumBps64;
    mathint pendingRateBefore = ghostOgPendingRate128;
    mathint pendingPublishedBefore = ghostOgPendingPublishedAt64;

    f(e, args);

    assert(ghostOgMoveAccumBps64 > spentBefore => ogSetToWaitCVL(pendingRateBefore, pendingPublishedBefore),
        "only a print set to wait, charged or reset, raises the spent moves");
}

// OG-ST-09a: a move window advanced with no print set to wait starts with nothing spent.
rule stOgAWindowAdvancedWithNoChargedPrintStartsUnspent(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_OG(f) } {
    setupOracleGateFixedValidState(e);

    mathint windowEndBefore = ghostOgWindowEnd64;
    mathint pendingRateBefore = ghostOgPendingRate128;
    mathint pendingPublishedBefore = ghostOgPendingPublishedAt64;

    f(e, args);

    bool setToWait = ogSetToWaitCVL(pendingRateBefore, pendingPublishedBefore);

    assert(ghostOgWindowEnd64 != windowEndBefore && !setToWait => ghostOgMoveAccumBps64 == 0,
        "a window advanced with no print set to wait starts with nothing spent");
}

// OG-ST-10a: inside a live move window the spent moves change only with the waiting print.
rule stOgALiveWindowKeepsItsSpentMovesWhileNoPrintWaitsAnew(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_OG(f) } {
    setupOracleGateFixedValidState(e);

    mathint windowEndBefore = ghostOgWindowEnd64;
    mathint spentBefore = ghostOgMoveAccumBps64;
    mathint pendingRateBefore = ghostOgPendingRate128;
    mathint pendingPublishedBefore = ghostOgPendingPublishedAt64;

    f(e, args);

    bool pendingKept = ghostOgPendingRate128 == pendingRateBefore
        && ghostOgPendingPublishedAt64 == pendingPublishedBefore;

    assert(to_mathint(e.block.timestamp) < windowEndBefore && pendingKept => ghostOgMoveAccumBps64 == spentBefore,
        "inside a live window the spent moves change only with a waiting print set, replaced, dropped or reset");
}

// --- high_level ---

// OG-HL-04a: an acceptance adds its move from the live rate, rounded up, to a live window's spend less any refund.
rule hlOgAnAcceptanceSpendsItsMoveFromTheLiveRateLessTheRefund(env e) {
    setupOracleGateFixedValidState(e);

    mathint liveBefore = ogLiveRateCVL(e);
    mathint spentBefore = ghostOgMoveAccumBps64;
    mathint windowEndBefore = ghostOgWindowEnd64;
    mathint chargeBack = ogChargeBackCVL(e);
    mathint printRate = ogPrintRate();
    mathint deviation = printRate > liveBefore ? printRate - liveBefore : liveBefore - printRate;
    mathint move = (deviation * BPS_OG_CVL() + liveBefore - 1) / liveBefore;
    mathint carried = to_mathint(e.block.timestamp) >= windowEndBefore ? 0 : spentBefore;

    bool accepted; uint256 newRate; DataTypes.RejectReason reason;
    accepted, newRate, reason = _OracleGate.poke(e, ghostOgCurrencyId);

    assert(accepted => ghostOgMoveAccumBps64 == carried - chargeBack + move,
        "an acceptance spends its move from the live rate, rounded up, less a replaced waiting print's charge");
}
