// Own layer for the baseline: one symbolic currency, so every per currency row is a scalar mirror.

import "../MetaVifi_base.spec";
import "../depth/MetaVifi_pool_removal_tie_single.spec";

definition MV_MIN_INT24() returns mathint = -8388608;
definition MV_MAX_INT24() returns mathint = 8388607;

// --- Currency Registry ---

persistent ghost address ghostMvOneCurrencyFt {
    init_state axiom ghostMvOneCurrencyFt == 0;
}
hook Sload address val _MetaVifi.currencies[KEY bytes32 id].ft {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(!VALID_CURRENCY(id)
        || ghostMvOneCurrencyFt == val, "SAFE: binds the read to the currency's fiat token");
}
hook Sstore _MetaVifi.currencies[KEY bytes32 id].ft address val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvOneCurrencyFt = val;
}

persistent ghost address ghostMvOneCurrencyRt {
    init_state axiom ghostMvOneCurrencyRt == 0;
}
hook Sload address val _MetaVifi.currencies[KEY bytes32 id].rt {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(!VALID_CURRENCY(id)
        || ghostMvOneCurrencyRt == val, "SAFE: binds the read to the currency's redemption token");
}
hook Sstore _MetaVifi.currencies[KEY bytes32 id].rt address val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvOneCurrencyRt = val;
}

persistent ghost address ghostMvOneCurrencyRateSource {
    init_state axiom ghostMvOneCurrencyRateSource == 0;
}
hook Sload address val _MetaVifi.currencies[KEY bytes32 id].rateSource {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(!VALID_CURRENCY(id)
        || ghostMvOneCurrencyRateSource == val, "SAFE: binds the read to the currency's rate source");
}
hook Sstore _MetaVifi.currencies[KEY bytes32 id].rateSource address val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvOneCurrencyRateSource = val;
}

persistent ghost MetaVifiHarness.Currency ghostMvOneCurrencyVpammKeyCurrency0 {
    init_state axiom ghostMvOneCurrencyVpammKeyCurrency0 == 0;
}
hook Sload MetaVifiHarness.Currency val _MetaVifi.currencies[KEY bytes32 id].vpammKey.currency0 {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(!VALID_CURRENCY(id)
        || ghostMvOneCurrencyVpammKeyCurrency0 == val, "SAFE: binds the read to the vpAMM key's first token");
}
hook Sstore _MetaVifi.currencies[KEY bytes32 id].vpammKey.currency0 MetaVifiHarness.Currency val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvOneCurrencyVpammKeyCurrency0 = val;
}

persistent ghost MetaVifiHarness.Currency ghostMvOneCurrencyVpammKeyCurrency1 {
    init_state axiom ghostMvOneCurrencyVpammKeyCurrency1 == 0;
}
hook Sload MetaVifiHarness.Currency val _MetaVifi.currencies[KEY bytes32 id].vpammKey.currency1 {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(!VALID_CURRENCY(id)
        || ghostMvOneCurrencyVpammKeyCurrency1 == val, "SAFE: binds the read to the vpAMM key's second token");
}
hook Sstore _MetaVifi.currencies[KEY bytes32 id].vpammKey.currency1 MetaVifiHarness.Currency val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvOneCurrencyVpammKeyCurrency1 = val;
}

// SAFE: the axioms restate the width of the uint24 field this ghost mirrors.
persistent ghost mathint ghostMvOneCurrencyVpammKeyFee24 {
    init_state axiom ghostMvOneCurrencyVpammKeyFee24 == 0;
    axiom ghostMvOneCurrencyVpammKeyFee24 >= 0 && ghostMvOneCurrencyVpammKeyFee24 <= max_uint24;
}
hook Sload uint24 val _MetaVifi.currencies[KEY bytes32 id].vpammKey.fee {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(!VALID_CURRENCY(id)
        || require_uint24(ghostMvOneCurrencyVpammKeyFee24) == val, "SAFE: binds the read to the vpAMM key's fee");
}
hook Sstore _MetaVifi.currencies[KEY bytes32 id].vpammKey.fee uint24 val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvOneCurrencyVpammKeyFee24 = val;
}

// SAFE: the axioms restate the width of the int24 field this ghost mirrors.
persistent ghost mathint ghostMvOneCurrencyVpammKeyTickSpacing24 {
    init_state axiom ghostMvOneCurrencyVpammKeyTickSpacing24 == 0;
    axiom ghostMvOneCurrencyVpammKeyTickSpacing24 >= MV_MIN_INT24()
        && ghostMvOneCurrencyVpammKeyTickSpacing24 <= MV_MAX_INT24();
}
hook Sload int24 val _MetaVifi.currencies[KEY bytes32 id].vpammKey.tickSpacing {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(!VALID_CURRENCY(id)
        || ghostMvOneCurrencyVpammKeyTickSpacing24 == to_mathint(val),
        "SAFE: binds the read to the vpAMM key's tick spacing");
}
hook Sstore _MetaVifi.currencies[KEY bytes32 id].vpammKey.tickSpacing int24 val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvOneCurrencyVpammKeyTickSpacing24 = to_mathint(val);
}

persistent ghost address ghostMvOneCurrencyVpammKeyHooks {
    init_state axiom ghostMvOneCurrencyVpammKeyHooks == 0;
}
hook Sload address val _MetaVifi.currencies[KEY bytes32 id].vpammKey.hooks {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(!VALID_CURRENCY(id)
        || ghostMvOneCurrencyVpammKeyHooks == val, "SAFE: binds the read to the vpAMM key's hook");
}
hook Sstore _MetaVifi.currencies[KEY bytes32 id].vpammKey.hooks address val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvOneCurrencyVpammKeyHooks = val;
}

persistent ghost bool ghostMvOneCurrencyFtIsCurrency0 {
    init_state axiom ghostMvOneCurrencyFtIsCurrency0 == false;
}
hook Sload bool val _MetaVifi.currencies[KEY bytes32 id].ftIsCurrency0 {
    require(VALID_CURRENCY(id) || !val,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(!VALID_CURRENCY(id)
        || ghostMvOneCurrencyFtIsCurrency0 == val, "SAFE: binds the read to the fiat token's side in the vpAMM key");
}
hook Sstore _MetaVifi.currencies[KEY bytes32 id].ftIsCurrency0 bool val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvOneCurrencyFtIsCurrency0 = val;
}

persistent ghost MetaVifiHarness.Currency ghostMvOneCurrencySsammKeyCurrency0 {
    init_state axiom ghostMvOneCurrencySsammKeyCurrency0 == 0;
}
hook Sload MetaVifiHarness.Currency val _MetaVifi.currencies[KEY bytes32 id].ssammKey.currency0 {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(!VALID_CURRENCY(id)
        || ghostMvOneCurrencySsammKeyCurrency0 == val, "SAFE: binds the read to the ssAMM key's first token");
}
hook Sstore _MetaVifi.currencies[KEY bytes32 id].ssammKey.currency0 MetaVifiHarness.Currency val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvOneCurrencySsammKeyCurrency0 = val;
}

persistent ghost MetaVifiHarness.Currency ghostMvOneCurrencySsammKeyCurrency1 {
    init_state axiom ghostMvOneCurrencySsammKeyCurrency1 == 0;
}
hook Sload MetaVifiHarness.Currency val _MetaVifi.currencies[KEY bytes32 id].ssammKey.currency1 {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(!VALID_CURRENCY(id)
        || ghostMvOneCurrencySsammKeyCurrency1 == val, "SAFE: binds the read to the ssAMM key's second token");
}
hook Sstore _MetaVifi.currencies[KEY bytes32 id].ssammKey.currency1 MetaVifiHarness.Currency val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvOneCurrencySsammKeyCurrency1 = val;
}

// SAFE: the axioms restate the width of the uint24 field this ghost mirrors.
persistent ghost mathint ghostMvOneCurrencySsammKeyFee24 {
    init_state axiom ghostMvOneCurrencySsammKeyFee24 == 0;
    axiom ghostMvOneCurrencySsammKeyFee24 >= 0 && ghostMvOneCurrencySsammKeyFee24 <= max_uint24;
}
hook Sload uint24 val _MetaVifi.currencies[KEY bytes32 id].ssammKey.fee {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(!VALID_CURRENCY(id)
        || require_uint24(ghostMvOneCurrencySsammKeyFee24) == val, "SAFE: binds the read to the ssAMM key's fee");
}
hook Sstore _MetaVifi.currencies[KEY bytes32 id].ssammKey.fee uint24 val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvOneCurrencySsammKeyFee24 = val;
}

// SAFE: the axioms restate the width of the int24 field this ghost mirrors.
persistent ghost mathint ghostMvOneCurrencySsammKeyTickSpacing24 {
    init_state axiom ghostMvOneCurrencySsammKeyTickSpacing24 == 0;
    axiom ghostMvOneCurrencySsammKeyTickSpacing24 >= MV_MIN_INT24()
        && ghostMvOneCurrencySsammKeyTickSpacing24 <= MV_MAX_INT24();
}
hook Sload int24 val _MetaVifi.currencies[KEY bytes32 id].ssammKey.tickSpacing {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(!VALID_CURRENCY(id)
        || ghostMvOneCurrencySsammKeyTickSpacing24 == to_mathint(val),
        "SAFE: binds the read to the ssAMM key's tick spacing");
}
hook Sstore _MetaVifi.currencies[KEY bytes32 id].ssammKey.tickSpacing int24 val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvOneCurrencySsammKeyTickSpacing24 = to_mathint(val);
}

persistent ghost address ghostMvOneCurrencySsammKeyHooks {
    init_state axiom ghostMvOneCurrencySsammKeyHooks == 0;
}
hook Sload address val _MetaVifi.currencies[KEY bytes32 id].ssammKey.hooks {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(!VALID_CURRENCY(id)
        || ghostMvOneCurrencySsammKeyHooks == val, "SAFE: binds the read to the ssAMM key's hook");
}
hook Sstore _MetaVifi.currencies[KEY bytes32 id].ssammKey.hooks address val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvOneCurrencySsammKeyHooks = val;
}

persistent ghost address ghostMvOneCurrencyRwaFiat {
    init_state axiom ghostMvOneCurrencyRwaFiat == 0;
}
hook Sload address val _MetaVifi.currencies[KEY bytes32 id].rwaFiat {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(!VALID_CURRENCY(id)
        || ghostMvOneCurrencyRwaFiat == val, "SAFE: binds the read to the Issuer's real world fiat token");
}
hook Sstore _MetaVifi.currencies[KEY bytes32 id].rwaFiat address val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvOneCurrencyRwaFiat = val;
}

persistent ghost address ghostMvOneCurrencyIssuer {
    init_state axiom ghostMvOneCurrencyIssuer == 0;
}
hook Sload address val _MetaVifi.currencies[KEY bytes32 id].issuer {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(!VALID_CURRENCY(id)
        || ghostMvOneCurrencyIssuer == val, "SAFE: binds the read to the Issuer");
}
hook Sstore _MetaVifi.currencies[KEY bytes32 id].issuer address val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvOneCurrencyIssuer = val;
}

// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mathint ghostMvOneCurrencyProvision256 {
    init_state axiom ghostMvOneCurrencyProvision256 == 0;
    axiom ghostMvOneCurrencyProvision256 >= 0 && ghostMvOneCurrencyProvision256 <= max_uint256;
}
hook Sload uint256 val _MetaVifi.currencies[KEY bytes32 id].provision {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(!VALID_CURRENCY(id)
        || require_uint256(ghostMvOneCurrencyProvision256) == val, "SAFE: binds the read to the genesis provision");
}
hook Sstore _MetaVifi.currencies[KEY bytes32 id].provision uint256 val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvOneCurrencyProvision256 = val;
}

// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mathint ghostMvOneCurrencyPremium256 {
    init_state axiom ghostMvOneCurrencyPremium256 == 0;
    axiom ghostMvOneCurrencyPremium256 >= 0 && ghostMvOneCurrencyPremium256 <= max_uint256;
}
hook Sload uint256 val _MetaVifi.currencies[KEY bytes32 id].premium {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(!VALID_CURRENCY(id)
        || require_uint256(ghostMvOneCurrencyPremium256) == val, "SAFE: binds the read to the vpAMM opening price");
}
hook Sstore _MetaVifi.currencies[KEY bytes32 id].premium uint256 val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvOneCurrencyPremium256 = val;
}

// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mathint ghostMvOneCurrencyBuffer256 {
    init_state axiom ghostMvOneCurrencyBuffer256 == 0;
    axiom ghostMvOneCurrencyBuffer256 >= 0 && ghostMvOneCurrencyBuffer256 <= max_uint256;
}
hook Sload uint256 val _MetaVifi.currencies[KEY bytes32 id].buffer {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(!VALID_CURRENCY(id)
        || require_uint256(ghostMvOneCurrencyBuffer256) == val, "SAFE: binds the read to the genesis headroom share");
}
hook Sstore _MetaVifi.currencies[KEY bytes32 id].buffer uint256 val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvOneCurrencyBuffer256 = val;
}

// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mathint ghostMvOneCurrencyGamma256 {
    init_state axiom ghostMvOneCurrencyGamma256 == 0;
    axiom ghostMvOneCurrencyGamma256 >= 0 && ghostMvOneCurrencyGamma256 <= max_uint256;
}
hook Sload uint256 val _MetaVifi.currencies[KEY bytes32 id].gamma {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(!VALID_CURRENCY(id)
        || require_uint256(ghostMvOneCurrencyGamma256) == val, "SAFE: binds the read to the fee rate");
}
hook Sstore _MetaVifi.currencies[KEY bytes32 id].gamma uint256 val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvOneCurrencyGamma256 = val;
}

// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mathint ghostMvOneCurrencyAlphaBps256 {
    init_state axiom ghostMvOneCurrencyAlphaBps256 == 0;
    axiom ghostMvOneCurrencyAlphaBps256 >= 0 && ghostMvOneCurrencyAlphaBps256 <= max_uint256;
}
hook Sload uint256 val _MetaVifi.currencies[KEY bytes32 id].alphaBps {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(!VALID_CURRENCY(id)
        || require_uint256(ghostMvOneCurrencyAlphaBps256) == val,
        "SAFE: binds the read to the vault's share of the fee");
}
hook Sstore _MetaVifi.currencies[KEY bytes32 id].alphaBps uint256 val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvOneCurrencyAlphaBps256 = val;
}

// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mathint ghostMvOneCurrencyGenesisOr256 {
    init_state axiom ghostMvOneCurrencyGenesisOr256 == 0;
    axiom ghostMvOneCurrencyGenesisOr256 >= 0 && ghostMvOneCurrencyGenesisOr256 <= max_uint256;
}
// Loads of the genesis rate: an expansion loads it only at the forward fill's floor read, so a rule around an
// expansion reads this count to show that read was entered.
persistent ghost mathint ghostMvGenesisOrReads;
hook Sload uint256 val _MetaVifi.currencies[KEY bytes32 id].genesisOr {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(!VALID_CURRENCY(id)
        || require_uint256(ghostMvOneCurrencyGenesisOr256) == val,
        "SAFE: binds the read to the reference rate at genesis");
    ghostMvGenesisOrReads = ghostMvGenesisOrReads + 1;
}
hook Sstore _MetaVifi.currencies[KEY bytes32 id].genesisOr uint256 val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvOneCurrencyGenesisOr256 = val;
}

// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mathint ghostMvOneCurrencySU256 {
    init_state axiom ghostMvOneCurrencySU256 == 0;
    axiom ghostMvOneCurrencySU256 >= 0 && ghostMvOneCurrencySU256 <= max_uint256;
}
hook Sload uint256 val _MetaVifi.currencies[KEY bytes32 id].sU {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(!VALID_CURRENCY(id)
        || require_uint256(ghostMvOneCurrencySU256) == val, "SAFE: binds the read to the currency's escrow");
}
hook Sstore _MetaVifi.currencies[KEY bytes32 id].sU uint256 val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvOneCurrencySU256 = val;
}

// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mathint ghostMvOneCurrencyZF256 {
    init_state axiom ghostMvOneCurrencyZF256 == 0;
    axiom ghostMvOneCurrencyZF256 >= 0 && ghostMvOneCurrencyZF256 <= max_uint256;
}
hook Sload uint256 val _MetaVifi.currencies[KEY bytes32 id].zF {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(!VALID_CURRENCY(id)
        || require_uint256(ghostMvOneCurrencyZF256) == val, "SAFE: binds the read to the parked fiat token book");
}
hook Sstore _MetaVifi.currencies[KEY bytes32 id].zF uint256 val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvOneCurrencyZF256 = val;
}

// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mathint ghostMvOneCurrencyZR256 {
    init_state axiom ghostMvOneCurrencyZR256 == 0;
    axiom ghostMvOneCurrencyZR256 >= 0 && ghostMvOneCurrencyZR256 <= max_uint256;
}
hook Sload uint256 val _MetaVifi.currencies[KEY bytes32 id].zR {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(!VALID_CURRENCY(id)
        || require_uint256(ghostMvOneCurrencyZR256) == val, "SAFE: binds the read to the parked redemption token book");
}
hook Sstore _MetaVifi.currencies[KEY bytes32 id].zR uint256 val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvOneCurrencyZR256 = val;
}

// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mathint ghostMvOneCurrencyHU256 {
    init_state axiom ghostMvOneCurrencyHU256 == 0;
    axiom ghostMvOneCurrencyHU256 >= 0 && ghostMvOneCurrencyHU256 <= max_uint256;
}
hook Sload uint256 val _MetaVifi.currencies[KEY bytes32 id].hU {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(!VALID_CURRENCY(id)
        || require_uint256(ghostMvOneCurrencyHU256) == val, "SAFE: binds the read to the currency's hub");
}
hook Sstore _MetaVifi.currencies[KEY bytes32 id].hU uint256 val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvOneCurrencyHU256 = val;
}

// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mathint ghostMvOneCurrencyQU256 {
    init_state axiom ghostMvOneCurrencyQU256 == 0;
    axiom ghostMvOneCurrencyQU256 >= 0 && ghostMvOneCurrencyQU256 <= max_uint256;
}
hook Sload uint256 val _MetaVifi.currencies[KEY bytes32 id].qU {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(!VALID_CURRENCY(id)
        || require_uint256(ghostMvOneCurrencyQU256) == val, "SAFE: binds the read to the vault's fee book");
}
hook Sstore _MetaVifi.currencies[KEY bytes32 id].qU uint256 val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvOneCurrencyQU256 = val;
}

// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mathint ghostMvOneCurrencyBU256 {
    init_state axiom ghostMvOneCurrencyBU256 == 0;
    axiom ghostMvOneCurrencyBU256 >= 0 && ghostMvOneCurrencyBU256 <= max_uint256;
}
hook Sload uint256 val _MetaVifi.currencies[KEY bytes32 id].bU {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(!VALID_CURRENCY(id)
        || require_uint256(ghostMvOneCurrencyBU256) == val, "SAFE: binds the read to the Guarantor's fee book");
}
hook Sstore _MetaVifi.currencies[KEY bytes32 id].bU uint256 val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvOneCurrencyBU256 = val;
}

persistent ghost bool ghostMvOneCurrencyTerminated {
    init_state axiom ghostMvOneCurrencyTerminated == false;
}
hook Sload bool val _MetaVifi.currencies[KEY bytes32 id].terminated {
    require(VALID_CURRENCY(id) || !val,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(!VALID_CURRENCY(id)
        || ghostMvOneCurrencyTerminated == val, "SAFE: binds the read to the currency's terminated flag");
}
hook Sstore _MetaVifi.currencies[KEY bytes32 id].terminated bool val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvOneCurrencyTerminated = val;
}

// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mathint ghostMvOneCurrencyLockedD256 {
    init_state axiom ghostMvOneCurrencyLockedD256 == 0;
    axiom ghostMvOneCurrencyLockedD256 >= 0 && ghostMvOneCurrencyLockedD256 <= max_uint256;
}
hook Sload uint256 val _MetaVifi.currencies[KEY bytes32 id].lockedD {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(!VALID_CURRENCY(id)
        || require_uint256(ghostMvOneCurrencyLockedD256) == val,
        "SAFE: binds the read to the claim rate fixed at termination");
}
hook Sstore _MetaVifi.currencies[KEY bytes32 id].lockedD uint256 val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvOneCurrencyLockedD256 = val;
}

persistent ghost MetaVifiHarness.Currency ghostMvOneCurrencyVarqKeyCurrency0 {
    init_state axiom ghostMvOneCurrencyVarqKeyCurrency0 == 0;
}
hook Sload MetaVifiHarness.Currency val _MetaVifi.currencies[KEY bytes32 id].varqKey.currency0 {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(!VALID_CURRENCY(id)
        || ghostMvOneCurrencyVarqKeyCurrency0 == val, "SAFE: binds the read to the VARQ key's first token");
}
hook Sstore _MetaVifi.currencies[KEY bytes32 id].varqKey.currency0 MetaVifiHarness.Currency val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvOneCurrencyVarqKeyCurrency0 = val;
}

persistent ghost MetaVifiHarness.Currency ghostMvOneCurrencyVarqKeyCurrency1 {
    init_state axiom ghostMvOneCurrencyVarqKeyCurrency1 == 0;
}
hook Sload MetaVifiHarness.Currency val _MetaVifi.currencies[KEY bytes32 id].varqKey.currency1 {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(!VALID_CURRENCY(id)
        || ghostMvOneCurrencyVarqKeyCurrency1 == val, "SAFE: binds the read to the VARQ key's second token");
}
hook Sstore _MetaVifi.currencies[KEY bytes32 id].varqKey.currency1 MetaVifiHarness.Currency val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvOneCurrencyVarqKeyCurrency1 = val;
}

// SAFE: the axioms restate the width of the uint24 field this ghost mirrors.
persistent ghost mathint ghostMvOneCurrencyVarqKeyFee24 {
    init_state axiom ghostMvOneCurrencyVarqKeyFee24 == 0;
    axiom ghostMvOneCurrencyVarqKeyFee24 >= 0 && ghostMvOneCurrencyVarqKeyFee24 <= max_uint24;
}
hook Sload uint24 val _MetaVifi.currencies[KEY bytes32 id].varqKey.fee {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(!VALID_CURRENCY(id)
        || require_uint24(ghostMvOneCurrencyVarqKeyFee24) == val, "SAFE: binds the read to the VARQ key's fee");
}
hook Sstore _MetaVifi.currencies[KEY bytes32 id].varqKey.fee uint24 val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvOneCurrencyVarqKeyFee24 = val;
}

// SAFE: the axioms restate the width of the int24 field this ghost mirrors.
persistent ghost mathint ghostMvOneCurrencyVarqKeyTickSpacing24 {
    init_state axiom ghostMvOneCurrencyVarqKeyTickSpacing24 == 0;
    axiom ghostMvOneCurrencyVarqKeyTickSpacing24 >= MV_MIN_INT24()
        && ghostMvOneCurrencyVarqKeyTickSpacing24 <= MV_MAX_INT24();
}
hook Sload int24 val _MetaVifi.currencies[KEY bytes32 id].varqKey.tickSpacing {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(!VALID_CURRENCY(id)
        || ghostMvOneCurrencyVarqKeyTickSpacing24 == to_mathint(val),
        "SAFE: binds the read to the VARQ key's tick spacing");
}
hook Sstore _MetaVifi.currencies[KEY bytes32 id].varqKey.tickSpacing int24 val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvOneCurrencyVarqKeyTickSpacing24 = to_mathint(val);
}

persistent ghost address ghostMvOneCurrencyVarqKeyHooks {
    init_state axiom ghostMvOneCurrencyVarqKeyHooks == 0;
}
hook Sload address val _MetaVifi.currencies[KEY bytes32 id].varqKey.hooks {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(!VALID_CURRENCY(id)
        || ghostMvOneCurrencyVarqKeyHooks == val, "SAFE: binds the read to the VARQ key's hook");
}
hook Sstore _MetaVifi.currencies[KEY bytes32 id].varqKey.hooks address val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvOneCurrencyVarqKeyHooks = val;
}

// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mathint ghostMvOneCurrencyXR256 {
    init_state axiom ghostMvOneCurrencyXR256 == 0;
    axiom ghostMvOneCurrencyXR256 >= 0 && ghostMvOneCurrencyXR256 <= max_uint256;
}
hook Sload uint256 val _MetaVifi.currencies[KEY bytes32 id].xR {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(!VALID_CURRENCY(id)
        || require_uint256(ghostMvOneCurrencyXR256) == val,
        "SAFE: binds the read to the redemption tokens in the core's vpAMM position");
}
hook Sstore _MetaVifi.currencies[KEY bytes32 id].xR uint256 val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvOneCurrencyXR256 = val;
}

// --- Per Currency Mappings ---

// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mathint ghostMvPausedUntilOfZero256 {
    init_state axiom ghostMvPausedUntilOfZero256 == 0;
    axiom ghostMvPausedUntilOfZero256 >= 0 && ghostMvPausedUntilOfZero256 <= max_uint256;
}
// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mathint ghostMvOnePausedUntilOf256 {
    init_state axiom ghostMvOnePausedUntilOf256 == 0;
    axiom ghostMvOnePausedUntilOf256 >= 0 && ghostMvOnePausedUntilOf256 <= max_uint256;
}
// Key zero holds the copy of the global deadline that every currency's theta clock reads; no currency uses it.
hook Sload uint256 val _MetaVifi.pausedUntilOf[KEY bytes32 id] {
    if (id == to_bytes32(0)) {
        require(require_uint256(ghostMvPausedUntilOfZero256) == val,
            "SAFE: binds the read to the global pause deadline copy");
    } else {
        require(VALID_CURRENCY(id) || val == 0,
            "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
        require(!VALID_CURRENCY(id) || require_uint256(ghostMvOnePausedUntilOf256) == val,
            "SAFE: binds the read to the currency's pause deadline");
    }
}
hook Sstore _MetaVifi.pausedUntilOf[KEY bytes32 id] uint256 val {
    if (id == to_bytes32(0)) {
        ghostMvPausedUntilOfZero256 = val;
    } else {
        require(VALID_CURRENCY(id),
            "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
        ghostMvOnePausedUntilOf256 = val;
    }
}

// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mathint ghostMvOneCosignedAtOf256 {
    init_state axiom ghostMvOneCosignedAtOf256 == 0;
    axiom ghostMvOneCosignedAtOf256 >= 0 && ghostMvOneCosignedAtOf256 <= max_uint256;
}
hook Sload uint256 val _MetaVifi.cosignedAtOf[KEY bytes32 id] {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(!VALID_CURRENCY(id)
        || require_uint256(ghostMvOneCosignedAtOf256) == val, "SAFE: binds the read to the currency's co-sign time");
}
hook Sstore _MetaVifi.cosignedAtOf[KEY bytes32 id] uint256 val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvOneCosignedAtOf256 = val;
}

// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mathint ghostMvOneDefendSpentOf256 {
    init_state axiom ghostMvOneDefendSpentOf256 == 0;
    axiom ghostMvOneDefendSpentOf256 >= 0 && ghostMvOneDefendSpentOf256 <= max_uint256;
}
hook Sload uint256 val _MetaVifi.defendSpentOf[KEY bytes32 id] {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(!VALID_CURRENCY(id)
        || require_uint256(ghostMvOneDefendSpentOf256) == val,
        "SAFE: binds the read to the currency's defend spend in its window");
}
hook Sstore _MetaVifi.defendSpentOf[KEY bytes32 id] uint256 val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvOneDefendSpentOf256 = val;
}

// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mathint ghostMvOneDefendWindowStartOf256 {
    init_state axiom ghostMvOneDefendWindowStartOf256 == 0;
    axiom ghostMvOneDefendWindowStartOf256 >= 0 && ghostMvOneDefendWindowStartOf256 <= max_uint256;
}
hook Sload uint256 val _MetaVifi.defendWindowStartOf[KEY bytes32 id] {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(!VALID_CURRENCY(id)
        || require_uint256(ghostMvOneDefendWindowStartOf256) == val,
        "SAFE: binds the read to the start of the currency's defend window");
}
hook Sstore _MetaVifi.defendWindowStartOf[KEY bytes32 id] uint256 val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvOneDefendWindowStartOf256 = val;
}

// NOTE: On the fixed code this ghost mirrors the forward fill's price pFwd, the premium limit's slot.
// SAFE: the axioms restate the width of the uint128 field this ghost mirrors.
persistent ghost mathint ghostMvOneOtcPremiumLimit128 {
    init_state axiom ghostMvOneOtcPremiumLimit128 == 0;
    axiom ghostMvOneOtcPremiumLimit128 >= 0 && ghostMvOneOtcPremiumLimit128 <= max_uint128;
}
hook Sload uint128 val _MetaVifi.otcOf[KEY bytes32 id].pFwd {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(!VALID_CURRENCY(id)
        || require_uint128(ghostMvOneOtcPremiumLimit128) == val,
        "SAFE: binds the read to the currency's forward door price");
}
hook Sstore _MetaVifi.otcOf[KEY bytes32 id].pFwd uint128 val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvOneOtcPremiumLimit128 = val;
}

// SAFE: the axioms restate the width of the uint128 field this ghost mirrors.
persistent ghost mathint ghostMvOneOtcFloorZF128 {
    init_state axiom ghostMvOneOtcFloorZF128 == 0;
    axiom ghostMvOneOtcFloorZF128 >= 0 && ghostMvOneOtcFloorZF128 <= max_uint128;
}
hook Sload uint128 val _MetaVifi.otcOf[KEY bytes32 id].floorZF {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(!VALID_CURRENCY(id)
        || require_uint128(ghostMvOneOtcFloorZF128) == val,
        "SAFE: binds the read to the currency's OTC floor on the parked fiat token book");
}
hook Sstore _MetaVifi.otcOf[KEY bytes32 id].floorZF uint128 val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvOneOtcFloorZF128 = val;
}

// SAFE: the axioms restate the width of the uint128 field this ghost mirrors.
persistent ghost mathint ghostMvOneOtcFloorZR128 {
    init_state axiom ghostMvOneOtcFloorZR128 == 0;
    axiom ghostMvOneOtcFloorZR128 >= 0 && ghostMvOneOtcFloorZR128 <= max_uint128;
}
hook Sload uint128 val _MetaVifi.otcOf[KEY bytes32 id].floorZR {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(!VALID_CURRENCY(id)
        || require_uint128(ghostMvOneOtcFloorZR128) == val,
        "SAFE: binds the read to the currency's OTC floor on the parked redemption book");
}
hook Sstore _MetaVifi.otcOf[KEY bytes32 id].floorZR uint128 val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvOneOtcFloorZR128 = val;
}

// NOTE: The reverse fill's price pRev, a field the fixed code adds; a pin of the desk never set reads it with pFwd.
// SAFE: the axioms restate the width of the uint128 field this ghost mirrors.
persistent ghost mathint ghostMvOneOtcPRev128 {
    init_state axiom ghostMvOneOtcPRev128 == 0;
    axiom ghostMvOneOtcPRev128 >= 0 && ghostMvOneOtcPRev128 <= max_uint128;
}
hook Sload uint128 val _MetaVifi.otcOf[KEY bytes32 id].pRev {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(!VALID_CURRENCY(id)
        || require_uint128(ghostMvOneOtcPRev128) == val,
        "SAFE: binds the read to the currency's reverse door price");
}
hook Sstore _MetaVifi.otcOf[KEY bytes32 id].pRev uint128 val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvOneOtcPRev128 = val;
}

// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mathint ghostMvOneRentPerShare256 {
    init_state axiom ghostMvOneRentPerShare256 == 0;
    axiom ghostMvOneRentPerShare256 >= 0 && ghostMvOneRentPerShare256 <= max_uint256;
}
hook Sload uint256 val _MetaVifi.rentPerShare[KEY bytes32 id] {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(!VALID_CURRENCY(id)
        || require_uint256(ghostMvOneRentPerShare256) == val, "SAFE: binds the read to the currency's rent index");
}
hook Sstore _MetaVifi.rentPerShare[KEY bytes32 id] uint256 val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvOneRentPerShare256 = val;
}

// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mathint ghostMvOneThetaMinOf256 {
    init_state axiom ghostMvOneThetaMinOf256 == 0;
    axiom ghostMvOneThetaMinOf256 >= 0 && ghostMvOneThetaMinOf256 <= max_uint256;
}
hook Sload uint256 val _MetaVifi.thetaMinOf[KEY bytes32 id] {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(!VALID_CURRENCY(id)
        || require_uint256(ghostMvOneThetaMinOf256) == val, "SAFE: binds the read to the currency's theta floor");
}
hook Sstore _MetaVifi.thetaMinOf[KEY bytes32 id] uint256 val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvOneThetaMinOf256 = val;
}

// SAFE: the axioms restate the width of the uint40 field this ghost mirrors.
persistent ghost mathint ghostMvOneThetaClockBreachedAt40 {
    init_state axiom ghostMvOneThetaClockBreachedAt40 == 0;
    axiom ghostMvOneThetaClockBreachedAt40 >= 0 && ghostMvOneThetaClockBreachedAt40 <= max_uint40;
}
hook Sload uint40 val _MetaVifi.thetaClockOf[KEY bytes32 id].breachedAt {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(!VALID_CURRENCY(id)
        || require_uint40(ghostMvOneThetaClockBreachedAt40) == val,
        "SAFE: binds the read to the start of the currency's open breach record");
}
hook Sstore _MetaVifi.thetaClockOf[KEY bytes32 id].breachedAt uint40 val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvOneThetaClockBreachedAt40 = val;
}

// SAFE: the axioms restate the width of the uint40 field this ghost mirrors.
persistent ghost mathint ghostMvOneThetaClockSince40 {
    init_state axiom ghostMvOneThetaClockSince40 == 0;
    axiom ghostMvOneThetaClockSince40 >= 0 && ghostMvOneThetaClockSince40 <= max_uint40;
}
hook Sload uint40 val _MetaVifi.thetaClockOf[KEY bytes32 id].since {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(!VALID_CURRENCY(id)
        || require_uint40(ghostMvOneThetaClockSince40) == val,
        "SAFE: binds the read to the start of the currency's current stretch");
}
hook Sstore _MetaVifi.thetaClockOf[KEY bytes32 id].since uint40 val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvOneThetaClockSince40 = val;
}

// SAFE: the axioms restate the width of the uint40 field this ghost mirrors.
persistent ghost mathint ghostMvOneThetaClockHeldSince40 {
    init_state axiom ghostMvOneThetaClockHeldSince40 == 0;
    axiom ghostMvOneThetaClockHeldSince40 >= 0 && ghostMvOneThetaClockHeldSince40 <= max_uint40;
}
hook Sload uint40 val _MetaVifi.thetaClockOf[KEY bytes32 id].heldSince {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(!VALID_CURRENCY(id)
        || require_uint40(ghostMvOneThetaClockHeldSince40) == val,
        "SAFE: binds the read to the start of the currency's interrupted recovery");
}
hook Sstore _MetaVifi.thetaClockOf[KEY bytes32 id].heldSince uint40 val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvOneThetaClockHeldSince40 = val;
}

// SAFE: the axioms restate the width of the uint40 field this ghost mirrors.
persistent ghost mathint ghostMvOneThetaClockBelowFor40 {
    init_state axiom ghostMvOneThetaClockBelowFor40 == 0;
    axiom ghostMvOneThetaClockBelowFor40 >= 0 && ghostMvOneThetaClockBelowFor40 <= max_uint40;
}
hook Sload uint40 val _MetaVifi.thetaClockOf[KEY bytes32 id].belowFor {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(!VALID_CURRENCY(id)
        || require_uint40(ghostMvOneThetaClockBelowFor40) == val,
        "SAFE: binds the read to the currency's seconds below the floor in ended stretches");
}
hook Sstore _MetaVifi.thetaClockOf[KEY bytes32 id].belowFor uint40 val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvOneThetaClockBelowFor40 = val;
}

// SAFE: the axioms restate the width of the uint40 field this ghost mirrors.
persistent ghost mathint ghostMvOneThetaClockPausedFor40 {
    init_state axiom ghostMvOneThetaClockPausedFor40 == 0;
    axiom ghostMvOneThetaClockPausedFor40 >= 0 && ghostMvOneThetaClockPausedFor40 <= max_uint40;
}
hook Sload uint40 val _MetaVifi.thetaClockOf[KEY bytes32 id].pausedFor {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(!VALID_CURRENCY(id)
        || require_uint40(ghostMvOneThetaClockPausedFor40) == val,
        "SAFE: binds the read to the currency's paused seconds inside stretches below");
}
hook Sstore _MetaVifi.thetaClockOf[KEY bytes32 id].pausedFor uint40 val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvOneThetaClockPausedFor40 = val;
}

// SAFE: the axioms restate the width of the uint40 field this ghost mirrors.
persistent ghost mathint ghostMvOneThetaClockPauseStartedAt40 {
    init_state axiom ghostMvOneThetaClockPauseStartedAt40 == 0;
    axiom ghostMvOneThetaClockPauseStartedAt40 >= 0 && ghostMvOneThetaClockPauseStartedAt40 <= max_uint40;
}
hook Sload uint40 val _MetaVifi.thetaClockOf[KEY bytes32 id].pauseStartedAt {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(!VALID_CURRENCY(id)
        || require_uint40(ghostMvOneThetaClockPauseStartedAt40) == val,
        "SAFE: binds the read to the start of the currency's unsettled pauses");
}
hook Sstore _MetaVifi.thetaClockOf[KEY bytes32 id].pauseStartedAt uint40 val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvOneThetaClockPauseStartedAt40 = val;
}

persistent ghost bool ghostMvOneThetaClockBelow {
    init_state axiom ghostMvOneThetaClockBelow == false;
}
hook Sload bool val _MetaVifi.thetaClockOf[KEY bytes32 id].below {
    require(VALID_CURRENCY(id) || !val,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(!VALID_CURRENCY(id)
        || ghostMvOneThetaClockBelow == val, "SAFE: binds the read to the currency's below the floor flag");
}
hook Sstore _MetaVifi.thetaClockOf[KEY bytes32 id].below bool val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvOneThetaClockBelow = val;
}

// The scalar mirrors hold one row: the second pinned id folds onto the first, every other id reads as unregistered,
// and a registerCurrency of another id is cut. Invariants take the fold alone; rules add one registered currency.
function setupMetaVifiCurrencyIdFold() {
    require(ghostMvCurrencyIdTwo == ghostMvCurrencyIdOne,
        "SCOPE: one pinned currency id, the one the scalar mirrors hold");
    require(ghostMvCurrencyIdsLength <= 1,
        "SCOPE: at most one registered currency, the one row the scalar mirrors hold");
    require(ghostMvCurrencyIdsLength == 1 => ghostMvCurrencyIdsElements[0] == ghostMvCurrencyIdOne,
        "SCOPE: the registered currency is the pinned one");
}

function setupMetaVifiCurrencyRegistrationPin() {
    require(ghostMvCurrencyIdsLength == 1 && ghostMvOneCurrencyFt != 0,
        "TRUSTED: the factory registered the baseline's one currency through createCurrency, out of scene");
}

function setupMetaVifiCurrencyMode() {
    setupMetaVifiCurrencyIdFold();
    setupMetaVifiCurrencyRegistrationPin();
}
