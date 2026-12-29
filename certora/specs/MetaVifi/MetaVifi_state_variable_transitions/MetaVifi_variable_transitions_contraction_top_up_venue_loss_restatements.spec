// A contraction's venue top-up and its currency's books, with the venue loss on a payout. Own file: its own model of
// the swap step.

import "MetaVifi_variable_transitions.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";
import "../setup/libmodels/VARQLib_model.spec";
import "../setup/venues/MetaVifi_venue_loss_past_float.spec";

// --- high_level ---

// MV-HL-195b: a contraction's venue top-up costs its currency only venue loss past the float, never rent.
// NOTE: MV-HL-195a restated: the code books a payout's venue loss past the free float against the live hub, vault
// fee book and escrow, never the rent book. The swap step writes nothing here: the function's own top-up is read
// alone.
rule hlMvAContractionsVenueTopUpTakesAtMostTheVenueLossPastTheFloat(env e, bytes32 id, int256 amount,
    address recipient, bytes data)
{
    SETUP_MV(e, e);
    setupMvVenueLossRecord();

    mathint escrowBefore = ghostMvOneCurrencySU256;
    mathint hubBefore = ghostMvOneCurrencyHU256;
    mathint vaultFeesBefore = ghostMvOneCurrencyQU256;
    mathint rentBookBefore = ghostMvOneCurrencyBU256;

    contraction(e, id, amount, recipient, data);

    assert(ghostMvOneCurrencyBU256 == rentBookBefore, "the rent book stays where it was");
    assert(ghostMvOneCurrencySU256 <= escrowBefore && ghostMvOneCurrencyHU256 <= hubBefore
        && ghostMvOneCurrencyQU256 <= vaultFeesBefore, "the escrow, the hub and the vault's fee book never rise");
    assert((escrowBefore - ghostMvOneCurrencySU256) + (hubBefore - ghostMvOneCurrencyHU256)
        + (vaultFeesBefore - ghostMvOneCurrencyQU256) <= MV_VENUE_LOSS_PAST_FLOAT(),
        "they fall in all by at most the venue loss the free float leaves");
}
