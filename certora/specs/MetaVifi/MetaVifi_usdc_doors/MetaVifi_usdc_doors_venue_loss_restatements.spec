// The swaps' fee book rule restated for the venue loss on a payout. Own file: new rules only, so the old files and
// their runs keep their closures; the old rule stays in them. The swaps file's four imports, not the file:
// its two leg overrides only record mints and burns its own rules read, and bind only in their verify spec.

import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";
import "../setup/venues/MetaVifi_venue_loss_past_float.spec";

// --- variable_transitions ---

// MV-VT-61a: a swap costs the vault's fee book only venue loss past the float, never rent.
// NOTE: MV-VT-61 restated: the code books a payout's venue loss past the free float against the live vault fee book.
// UNSAFE: a purchase whose desk search takes a third step is not checked; we lose it
rule vtMvASwapLowersTheVaultFeeBookAtMostByTheVenueLossPastTheFloat(env e, method f, calldataarg args)
filtered {
    f -> f.selector == sig:expansion(bytes32, int256, address, bytes).selector
        || f.selector == sig:contraction(bytes32, int256, address, bytes).selector
} {
    SETUP_MV(e, e);
    setupMvVenueLossRecord();

    mathint vaultFeesBefore = ghostMvOneCurrencyQU256;
    mathint rentBookBefore = ghostMvOneCurrencyBU256;

    f(e, args);

    assert(vaultFeesBefore - ghostMvOneCurrencyQU256 <= MV_VENUE_LOSS_PAST_FLOAT(),
        "a swap lowers the vault's fee book by at most the venue loss the free float leaves");
    assert(ghostMvOneCurrencyBU256 >= rentBookBefore, "a swap never lowers the rent book");
}
