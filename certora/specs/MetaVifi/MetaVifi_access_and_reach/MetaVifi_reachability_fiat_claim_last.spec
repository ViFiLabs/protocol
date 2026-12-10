// A fiat claim can take the whole escrow a terminated currency has left. Own file: the baseline's airlock and waterfall models.

import "../MetaVifi_state_variable_transitions/MetaVifi_variable_transitions.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";

// MV-RC-45: a fiat claim can take the whole escrow a terminated currency has left.
rule rcMvAFiatClaimCanTakeTheWholeEscrowLeft(env e, bytes32 id, uint256 fiatAmount) {
    SETUP_MV(e, e);

    mathint escrowBefore = ghostMvOneCurrencySU256;

    claimFiat(e, id, fiatAmount);

    satisfy(escrowBefore > 0 && ghostMvOneCurrencySU256 == 0, "the last claim empties the escrow");
}
