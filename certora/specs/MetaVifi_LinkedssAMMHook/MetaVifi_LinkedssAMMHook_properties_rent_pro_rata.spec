// A rent claim pays its capped rent in the share of the rent book no loss wrote off. Own file: its own book mirror.

import "MetaVifi_LinkedssAMMHook_valid_state.spec";
import "setup/MetaVifi_LinkedssAMMHook_properties_definitions.spec";

// The rent a loss wrote off and its Guarantors have not yet claimed, mirrored here only, bound to storage at a read.
// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mathint ghostMsRentWrittenOffU256 {
    axiom ghostMsRentWrittenOffU256 >= 0 && ghostMsRentWrittenOffU256 <= max_uint256;
}

// The registered currency's written-off rent, read: the ghost is the stored value; other rows read as they are.
hook Sload uint256 val _MetaVifi.currencies[KEY bytes32 id].bLossU {
    require(!VALID_CURRENCY(id) || require_uint256(ghostMsRentWrittenOffU256) == val,
        "SAFE: binds the read to the written-off rent book");
}

// The registered currency's written-off rent, written: the ghost moves with it.
hook Sstore _MetaVifi.currencies[KEY bytes32 id].bLossU uint256 val {
    if (VALID_CURRENCY(id)) {
        ghostMsRentWrittenOffU256 = val;
    }
}

// --- high_level ---

// MS-HL-13a: a rent claim pays claimable rent, capped by the rent book, less the written-off share.
// NOTE: The rent book is the Beta book and the written-off rent together; the payout is the capped rent times the
// Beta book over the rent book, rounded down, and zero when the rent book is empty.
// NOTE: In its example the block number is 1; the claim never reads it.
rule hlMsRentClaimPaysTheClaimableRentProRataToTheRentBook(env e, bytes32 id, address holder) {
    setupMetaVifiLinkedssAMMHookValidState(e);

    mathint owedUsdc = msClaimableRentWad(holder) / USDC_TO_WAD_SS_CVL();
    mathint betaBefore = ghostMvOneCurrencyBU256;
    mathint rentBook = betaBefore + ghostMsRentWrittenOffU256;
    mathint capped = owedUsdc < rentBook ? owedUsdc : rentBook;
    mathint paid = rentBook == 0 ? 0 : capped * betaBefore / rentBook;

    uint256 usdcOut = _MetaVifi.claimRent(e, id, holder);

    assert(to_mathint(usdcOut) == paid, "a claim pays its capped rent in the share of the book a loss left standing");
}
