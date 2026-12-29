// A fiat or rent claim lowers its book by what it pays. Own file: high level rules of two doors, apart from the
// transition runs.

import "MetaVifi_variable_transitions.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";

// MV-HL-110: a fiat claim lowers its currency's escrow by exactly what it pays.
// UNSAFE: checked with one registered currency; we lose a second one
rule hlMvAFiatClaimLowersItsEscrowByWhatItPays(env e, bytes32 id, uint256 fiatAmount) {
    SETUP_MV(e, e);

    mathint escrowBefore = ghostMvOneCurrencySU256;

    uint256 paid = claimFiat(e, id, fiatAmount);

    assert(ghostMvOneCurrencySU256 == escrowBefore - paid, "the escrow falls by the dollars paid out");
}

// MV-HL-111: a fiat claim leaves its currency's hub and both fee books.
// UNSAFE: checked with one registered currency; we lose a second one
rule hlMvAFiatClaimLeavesTheHubAndBothFeeBooks(env e, bytes32 id, uint256 fiatAmount) {
    SETUP_MV(e, e);

    mathint hubBefore = ghostMvOneCurrencyHU256;
    mathint vaultFeesBefore = ghostMvOneCurrencyQU256;
    mathint rentBookBefore = ghostMvOneCurrencyBU256;

    claimFiat(e, id, fiatAmount);

    assert(ghostMvOneCurrencyHU256 == hubBefore && ghostMvOneCurrencyQU256 == vaultFeesBefore
        && ghostMvOneCurrencyBU256 == rentBookBefore, "the hub and both fee books stay where they were");
}

// MV-HL-112: a rent claim lowers its currency's rent book by exactly what it pays.
// UNSAFE: checked with one registered currency; we lose a second one
rule hlMvARentClaimLowersItsRentBookByWhatItPays(env e, bytes32 id, address holder) {
    SETUP_MV(e, e);

    mathint rentBookBefore = ghostMvOneCurrencyBU256;

    uint256 paid = claimRent(e, id, holder);

    assert(ghostMvOneCurrencyBU256 == rentBookBefore - paid, "the rent book falls by the dollars paid out");
}
