// What a declared termination takes and leaves. Own file: by topic only; the other declaration files could join it.

import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/termination/MetaVifi_mark_termination_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
import "../setup/termination/MetaVifi_mark_termination_cuts.spec";

// --- high_level ---

// MV-HL-06: a declared termination returns as the vault's take exactly its hub, fee share and released escrow.
// NOTE: Proved where the final mark books nothing, reached at one declare point.
rule hlMvDeclaredTerminationTakesExactlyTheBooksTheHoldersDoNotKeep(env e, bytes32 id) {
    setupMetaVifiValidState(e);

    mathint escrowBefore = ghostMvOneCurrencySU256;
    mathint hubBefore = ghostMvOneCurrencyHU256;
    mathint vaultFeeBefore = ghostMvOneCurrencyQU256;

    uint256 vaultTake = _MetaVifi.declareTermination(e, id);

    mathint escrowAfter = ghostMvOneCurrencySU256;

    assert(vaultTake == hubBefore + vaultFeeBefore + escrowBefore - escrowAfter,
        "the vault takes exactly the books the holders do not keep");
    assert(escrowAfter <= escrowBefore, "termination never adds to the holders' escrow");
}

// MV-HL-07: a declared termination leaves no hub and no vault fee share and keeps the Guarantors' rent book.
// NOTE: Assert proved on the shipped scene; reach witnessed at one declare point at loop bound 1, its books a model's.
rule hlMvDeclaredTerminationEmptiesHubAndFeeShareAndKeepsTheRentBook(env e, bytes32 id) {
    setupMetaVifiValidState(e);

    mathint rentBefore = ghostMvOneCurrencyBU256;

    _MetaVifi.declareTermination(e, id);

    mathint hubAfter = ghostMvOneCurrencyHU256;
    mathint vaultFeeAfter = ghostMvOneCurrencyQU256;
    mathint rentAfter = ghostMvOneCurrencyBU256;

    assert(hubAfter == 0 && vaultFeeAfter == 0, "termination leaves no hub and no vault fee share");
    assert(rentAfter == rentBefore, "termination leaves the Guarantors' rent book as it was");
}
