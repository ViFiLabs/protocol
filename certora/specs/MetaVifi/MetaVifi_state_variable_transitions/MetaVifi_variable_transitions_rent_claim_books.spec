// A rent claim lowers its rent book by what it pays. Own file: by topic only; it could join variable_transitions_fiat_claim.

import "MetaVifi_variable_transitions.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";

// MV-VT-26a: a rent claim lowers its currency's rent book by exactly what it pays and moves no other book of it.
rule vtMvARentClaimMovesOnlyItsRentBookByWhatItPaysOnTheSingleScene(env e, bytes32 id, address holder) {
    SETUP_MV(e, e);

    mathint escrowBefore = ghostMvOneCurrencySU256;
    mathint hubBefore = ghostMvOneCurrencyHU256;
    mathint vaultFeesBefore = ghostMvOneCurrencyQU256;
    mathint rentBookBefore = ghostMvOneCurrencyBU256;

    uint256 paid = claimRent(e, id, holder);

    assert(ghostMvOneCurrencyBU256 == rentBookBefore - paid, "the rent book falls by the dollars paid out");
    assert(ghostMvOneCurrencySU256 == escrowBefore && ghostMvOneCurrencyHU256 == hubBefore
        && ghostMvOneCurrencyQU256 == vaultFeesBefore, "the escrow, the hub and the vault's fee book stay put");
}
