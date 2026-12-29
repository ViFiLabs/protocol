// What a termination takes and leaves, and that a mark or a raise completes in a pause. Own file: by topic only.

import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/termination/MetaVifi_mark_termination_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
import "../setup/termination/MetaVifi_mark_termination_cuts.spec";

// --- high_level ---

// MV-HL-06: a declared termination gives the vault exactly the hub, its fee share and released escrow.
// NOTE: Proved where the final mark books nothing, reached at one declare point.
// UNSAFE: the mark that a termination runs first books nothing here; we lose its gain or loss
rule hlMvDeclaredTerminationTakesExactlyTheBooksTheHoldersDoNotKeep(env e, bytes32 id) {
    setupMetaVifiValidState(e);

    mathint escrowBefore = ghostMvOneCurrencySU256;
    mathint hubBefore = ghostMvOneCurrencyHU256;
    mathint vaultFeeBefore = ghostMvOneCurrencyQU256;

    uint256 vaultTake = _MetaVifi.declareTermination(e, id);

    mathint escrowAfter = ghostMvOneCurrencySU256;

    assert(vaultTake == hubBefore + vaultFeeBefore + escrowBefore - escrowAfter,
        "the vault takes exactly the books the holders do not keep");
}

// MV-HL-06a: a declared termination never raises the holders' escrow.
// UNSAFE: the mark that a termination runs first books nothing here; we lose its gain or loss
rule hlMvDeclaredTerminationNeverRaisesTheEscrow(env e, bytes32 id) {
    setupMetaVifiValidState(e);

    mathint escrowBefore = ghostMvOneCurrencySU256;

    _MetaVifi.declareTermination(e, id);

    mathint escrowAfter = ghostMvOneCurrencySU256;

    assert(escrowAfter <= escrowBefore, "termination never adds to the holders' escrow");
}

// MV-HL-07: a declared termination leaves the currency's hub and vault fee book at zero.
// NOTE: Assert proved on the shipped scene; reach witnessed at one declare point at loop bound 1, its books a model's.
rule hlMvDeclaredTerminationEmptiesHubAndFeeShare(env e, bytes32 id) {
    setupMetaVifiValidState(e);

    _MetaVifi.declareTermination(e, id);

    mathint hubAfter = ghostMvOneCurrencyHU256;
    mathint vaultFeeAfter = ghostMvOneCurrencyQU256;

    assert(hubAfter == 0 && vaultFeeAfter == 0, "termination leaves no hub and no vault fee share");
}

// MV-HL-07a: a declared termination leaves the Guarantors' rent book as it was.
rule hlMvDeclaredTerminationKeepsTheRentBook(env e, bytes32 id) {
    setupMetaVifiValidState(e);

    mathint rentBefore = ghostMvOneCurrencyBU256;

    _MetaVifi.declareTermination(e, id);

    mathint rentAfter = ghostMvOneCurrencyBU256;

    assert(rentAfter == rentBefore, "termination leaves the Guarantors' rent book as it was");
}

// MV-HL-27: a declared termination leaves no parked FT and no parked RT.
rule hlMvDeclaredTerminationLeavesNoParkedBooks(env e, bytes32 id) {
    setupMetaVifiValidState(e);

    _MetaVifi.declareTermination(e, id);

    assert(ghostMvOneCurrencyZF256 == 0 && ghostMvOneCurrencyZR256 == 0, "both parked books end at zero");
}

// MV-HL-28: a declared termination moves no USDC in or out of the core.
rule hlMvDeclaredTerminationMovesNoUsdc(env e, bytes32 id) {
    setupMetaVifiValidState(e);

    mathint usdcBefore = ghostERC20Balances128[_MetaVifi.usdc()][_MetaVifi];

    _MetaVifi.declareTermination(e, id);

    assert(ghostERC20Balances128[_MetaVifi.usdc()][_MetaVifi] == usdcBefore,
        "the vault's take stays a book, every USDC unit stays in the core");
}

// MV-HL-29: a closing enforced termination gives the vault exactly the hub, fee share and released escrow.
// NOTE: Holds as the final mark books nothing here. A real mark shifts the take.
// UNSAFE: the mark that a termination runs first books nothing here; we lose its gain or loss
rule hlMvEnforcedTerminationTakesExactlyTheBooksTheHoldersDoNotKeep(env e, bytes32 id) {
    setupMetaVifiValidState(e);

    mathint escrowBefore = ghostMvOneCurrencySU256;
    mathint hubBefore = ghostMvOneCurrencyHU256;
    mathint vaultFeeBefore = ghostMvOneCurrencyQU256;

    DataTypes.ThetaOutcome outcome;
    uint256 vaultTake;
    outcome, vaultTake = _MetaVifi.enforceTermination(e, id);

    mathint escrowAfter = ghostMvOneCurrencySU256;

    assert(outcome == DataTypes.ThetaOutcome.Closed
        => vaultTake == hubBefore + vaultFeeBefore + escrowBefore - escrowAfter,
        "a close by enforcement takes what the holders do not keep");
}

// --- reachability ---

// MV-RC-42: a yield mark can complete while the protocol and its currency are both paused.
// NOTE: The scene's mark writes nothing, so the witness may book no yield.
rule rcMvMarkYieldRunsWhilePaused(env e) {
    setupMetaVifiValidState(e);
    bool bothPaused = to_mathint(e.block.timestamp) < ghostMvPausedUntil256
        && to_mathint(e.block.timestamp) < ghostMvOnePausedUntilOf256;

    _MetaVifi.markYield(e);

    satisfy(bothPaused, "the keeper's mark runs through a protocol pause and a currency pause");
}

// MV-RC-43: a loss realization can complete while the protocol and its currency are both paused.
// NOTE: The scene's loss and pulls are free, so the raise may realize nothing.
rule rcMvRealizeForLossRunsWhilePaused(env e) {
    setupMetaVifiValidState(e);
    bool bothPaused = to_mathint(e.block.timestamp) < ghostMvPausedUntil256
        && to_mathint(e.block.timestamp) < ghostMvOnePausedUntilOf256;

    _MetaVifi.realizeForLoss(e);

    satisfy(bothPaused, "the keeper's raise runs through a protocol pause and a currency pause");
}

// MV-RC-44: an enforced termination can close a currency and give the vault its hub.
rule rcMvEnforcedTerminationCanCloseAndTakeTheHub(env e, bytes32 id) {
    setupMetaVifiValidState(e);

    mathint hubBefore = ghostMvOneCurrencyHU256;

    DataTypes.ThetaOutcome outcome;
    uint256 vaultTake;
    outcome, vaultTake = _MetaVifi.enforceTermination(e, id);

    satisfy(outcome == DataTypes.ThetaOutcome.Closed && vaultTake > 0 && hubBefore > 0,
        "the clock's close hands the vault a take with the hub in it");
}
