// The parts of the escrow and the rent that a raise cut, mirrored for the one registered currency.

import "MetaVifi_currency_single.spec";

// The holders' claims a loss wrote off and nobody claimed yet, USDC 6 dp.
// SAFE: the axiom restates the width of the uint256 field this ghost mirrors.
persistent ghost mathint ghostMvOneCurrencySLossU256 {
    init_state axiom ghostMvOneCurrencySLossU256 == 0;
    axiom ghostMvOneCurrencySLossU256 >= 0 && ghostMvOneCurrencySLossU256 <= max_uint256;
}
hook Sload uint256 val _MetaVifi.currencies[KEY bytes32 id].sLossU {
    require(!VALID_CURRENCY(id) || require_uint256(ghostMvOneCurrencySLossU256) == val,
        "SAFE: binds the read to the cut part of the currency's escrow");
}
hook Sstore _MetaVifi.currencies[KEY bytes32 id].sLossU uint256 val {
    if (VALID_CURRENCY(id)) {
        ghostMvOneCurrencySLossU256 = val;
    }
}

// The rent a loss wrote off and the Guarantors did not claim yet, USDC 6 dp.
// SAFE: the axiom restates the width of the uint256 field this ghost mirrors.
persistent ghost mathint ghostMvOneCurrencyBLossU256 {
    init_state axiom ghostMvOneCurrencyBLossU256 == 0;
    axiom ghostMvOneCurrencyBLossU256 >= 0 && ghostMvOneCurrencyBLossU256 <= max_uint256;
}
hook Sload uint256 val _MetaVifi.currencies[KEY bytes32 id].bLossU {
    require(!VALID_CURRENCY(id) || require_uint256(ghostMvOneCurrencyBLossU256) == val,
        "SAFE: binds the read to the cut part of the currency's rent book");
}
hook Sstore _MetaVifi.currencies[KEY bytes32 id].bLossU uint256 val {
    if (VALID_CURRENCY(id)) {
        ghostMvOneCurrencyBLossU256 = val;
    }
}

// What the currency's holders are owed, and what its Guarantors are owed: the book and the part a raise cut.
definition MV_ONE_ESCROW_WITH_CUT() returns mathint = ghostMvOneCurrencySU256 + ghostMvOneCurrencySLossU256;
definition MV_ONE_RENT_WITH_CUT() returns mathint = ghostMvOneCurrencyBU256 + ghostMvOneCurrencyBLossU256;
