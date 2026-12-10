// A fiat claim lowers its escrow by what it pays. Own file: by topic only; it could join variable_transitions_fiat_claim.

import "MetaVifi_variable_transitions.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";

// MV-VT-25a: a fiat claim lowers its currency's escrow by exactly what it pays and moves no other book of it.
rule vtMvAFiatClaimMovesOnlyItsEscrowByWhatItPaysOnTheSingleScene(env e, bytes32 id, uint256 fiatAmount) {
    SETUP_MV(e, e);

    mathint escrowBefore = ghostMvOneCurrencySU256;
    mathint hubBefore = ghostMvOneCurrencyHU256;
    mathint vaultFeesBefore = ghostMvOneCurrencyQU256;
    mathint rentBookBefore = ghostMvOneCurrencyBU256;

    uint256 paid = claimFiat(e, id, fiatAmount);

    assert(ghostMvOneCurrencySU256 == escrowBefore - paid, "the escrow falls by the dollars paid out");
    assert(ghostMvOneCurrencyHU256 == hubBefore && ghostMvOneCurrencyQU256 == vaultFeesBefore
        && ghostMvOneCurrencyBU256 == rentBookBefore, "the hub and both fee books stay where they were");
}
