// A rent claim's rule on the other books, restated for the venue loss on a payout. Own file: a new rule only.

import "MetaVifi_variable_transitions_fiat_claim_books.spec";
import "../setup/venues/MetaVifi_venue_loss_past_float.spec";

// --- high_level ---

// MV-HL-113a: a rent claim costs its currency's other books only venue loss past the float.
// NOTE: The code books a payout's venue loss past the free float against the live hub, vault fee book and escrow, so
// the three can fall with a rent claim, but only by that loss.
// UNSAFE: checked with one registered currency; we lose a second one
rule hlMvARentClaimTakesFromTheOtherBooksAtMostTheVenueLossPastTheFloat(env e, bytes32 id, address holder) {
    SETUP_MV(e, e);
    setupMvVenueLossRecord();

    mathint escrowBefore = ghostMvOneCurrencySU256;
    mathint hubBefore = ghostMvOneCurrencyHU256;
    mathint vaultFeesBefore = ghostMvOneCurrencyQU256;

    claimRent(e, id, holder);

    assert(ghostMvOneCurrencySU256 <= escrowBefore && ghostMvOneCurrencyHU256 <= hubBefore
        && ghostMvOneCurrencyQU256 <= vaultFeesBefore, "the escrow, the hub and the vault's fee book never rise");
    assert((escrowBefore - ghostMvOneCurrencySU256) + (hubBefore - ghostMvOneCurrencyHU256)
        + (vaultFeesBefore - ghostMvOneCurrencyQU256) <= MV_VENUE_LOSS_PAST_FLOAT(),
        "they fall in all by at most the venue loss the free float leaves");
}
