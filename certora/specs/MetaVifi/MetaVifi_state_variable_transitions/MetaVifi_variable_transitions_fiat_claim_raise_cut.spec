// What a fiat claim settles and pays once a raise cut the escrow. Own file: new rules of one call.

import "MetaVifi_variable_transitions.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";
import "../setup/currency/MetaVifi_currency_single_cut_books.spec";

// --- high_level ---

// MV-HL-107a: a fiat claim lowers the escrow plus its cut part by exactly the floored quotient.
// UNSAFE: checked with one registered currency; we lose a second one
rule hlMvAFiatClaimLowersTheEscrowWithItsCutByTheFlooredQuotient(env e, bytes32 id, uint256 fiatAmount) {
    SETUP_MV(e, e);

    mathint owedBefore = MV_ONE_ESCROW_WITH_CUT();
    uint256 claimRate = require_uint256(ghostMvOneCurrencyLockedD256);

    claimFiat(e, id, fiatAmount);

    // The claim as the library computes it, the same summary on the same inputs.
    mathint claim = mulDivDownCVL(fiatAmount, 1000000000000000000, claimRate) / 1000000000000;

    assert(owedBefore - MV_ONE_ESCROW_WITH_CUT() == claim,
        "the escrow and its cut part fall by exactly the floored quotient");
}

// MV-HL-107b: a fiat claim pays the floored quotient times the uncut share of the escrow.
// UNSAFE: checked with one registered currency; we lose a second one
rule hlMvAFiatClaimPaysTheShareNoLossCut(env e, bytes32 id, uint256 fiatAmount) {
    SETUP_MV(e, e);

    mathint escrowBefore = ghostMvOneCurrencySU256;
    mathint owedBefore = MV_ONE_ESCROW_WITH_CUT();
    uint256 claimRate = require_uint256(ghostMvOneCurrencyLockedD256);

    mathint paid = claimFiat(e, id, fiatAmount);

    // The claim and its paid share as the library computes them, the same summary on the same inputs.
    uint256 claim = require_uint256(mulDivDownCVL(fiatAmount, 1000000000000000000, claimRate) / 1000000000000);
    mathint share = 0;
    if (owedBefore != 0) {
        share = mulDivDownCVL(claim, require_uint256(escrowBefore), require_uint256(owedBefore));
    }
    assert(paid == share, "the claim pays its quotient times the escrow over the escrow and its cut part");
}

// --- reverts ---

// MV-RV-139a: a fiat claim above the escrow plus its cut part is refused whole.
// UNSAFE: checked with one registered currency; we lose a second one
rule rvMvAFiatClaimAboveTheEscrowWithItsCutIsRefusedWhole(env e, bytes32 id, uint256 fiatAmount) {
    SETUP_MV(e, e);

    mathint owed = MV_ONE_ESCROW_WITH_CUT();
    mathint claimRate = ghostMvOneCurrencyLockedD256;
    bool aboveWhatIsOwed = ghostMvOneCurrencyTerminated && claimRate > 0
        && fiatAmount * 10^18 >= (owed + 1) * 10^12 * claimRate;

    claimFiat@withrevert(e, id, fiatAmount);
    bool reverted = lastReverted;

    assert(aboveWhatIsOwed => reverted, "no claim settles more than the escrow and its cut part hold");
}
