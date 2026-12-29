// The parts of each currency's escrow and rent that a raise cut, mirrored per currency id.

import "MetaVifi_currency_multi.spec";

// The holders' claims a loss wrote off and nobody claimed yet, USDC 6 dp.
// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mapping(bytes32 => mathint) ghostMvCurrencySLossU256 {
    init_state axiom forall bytes32 k. ghostMvCurrencySLossU256[k] == 0;
    axiom forall bytes32 k. ghostMvCurrencySLossU256[k] >= 0 && ghostMvCurrencySLossU256[k] <= max_uint256;
}
hook Sload uint256 val _MetaVifi.currencies[KEY bytes32 id].sLossU {
    require(require_uint256(ghostMvCurrencySLossU256[id]) == val,
        "SAFE: binds the read to the cut part of the currency's escrow");
}
hook Sstore _MetaVifi.currencies[KEY bytes32 id].sLossU uint256 val {
    ghostMvCurrencySLossU256[id] = val;
}

// The rent a loss wrote off and the Guarantors did not claim yet, USDC 6 dp.
// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mapping(bytes32 => mathint) ghostMvCurrencyBLossU256 {
    init_state axiom forall bytes32 k. ghostMvCurrencyBLossU256[k] == 0;
    axiom forall bytes32 k. ghostMvCurrencyBLossU256[k] >= 0 && ghostMvCurrencyBLossU256[k] <= max_uint256;
}
hook Sload uint256 val _MetaVifi.currencies[KEY bytes32 id].bLossU {
    require(require_uint256(ghostMvCurrencyBLossU256[id]) == val,
        "SAFE: binds the read to the cut part of the currency's rent book");
}
hook Sstore _MetaVifi.currencies[KEY bytes32 id].bLossU uint256 val {
    ghostMvCurrencyBLossU256[id] = val;
}
