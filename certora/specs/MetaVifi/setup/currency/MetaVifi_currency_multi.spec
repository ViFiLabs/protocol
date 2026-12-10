// Keyed layer of the two currency lanes: rows kept apart by id, so a call on one id is read against another id's rows.

import "../MetaVifi_base.spec";
import "../depth/MetaVifi_pool_removal_tie_multi.spec";

definition MV_MIN_INT24() returns mathint = -8388608;
definition MV_MAX_INT24() returns mathint = 8388607;

// --- Currency Registry ---

persistent ghost mapping(bytes32 => address) ghostMvCurrencyFt {
    init_state axiom forall bytes32 k. ghostMvCurrencyFt[k] == 0;
}
hook Sload address val _MetaVifi.currencies[KEY bytes32 id].ft {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(ghostMvCurrencyFt[id] == val, "SAFE: binds the read to the currency's fiat token");
}
hook Sstore _MetaVifi.currencies[KEY bytes32 id].ft address val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvCurrencyFt[id] = val;
}

persistent ghost mapping(bytes32 => address) ghostMvCurrencyRt {
    init_state axiom forall bytes32 k. ghostMvCurrencyRt[k] == 0;
}
hook Sload address val _MetaVifi.currencies[KEY bytes32 id].rt {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(ghostMvCurrencyRt[id] == val, "SAFE: binds the read to the currency's redemption token");
}
hook Sstore _MetaVifi.currencies[KEY bytes32 id].rt address val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvCurrencyRt[id] = val;
}

persistent ghost mapping(bytes32 => address) ghostMvCurrencyRateSource {
    init_state axiom forall bytes32 k. ghostMvCurrencyRateSource[k] == 0;
}
hook Sload address val _MetaVifi.currencies[KEY bytes32 id].rateSource {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(ghostMvCurrencyRateSource[id] == val, "SAFE: binds the read to the currency's rate source");
}
hook Sstore _MetaVifi.currencies[KEY bytes32 id].rateSource address val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvCurrencyRateSource[id] = val;
}

persistent ghost mapping(bytes32 => MetaVifiHarness.Currency) ghostMvCurrencyVpammKeyCurrency0 {
    init_state axiom forall bytes32 k. ghostMvCurrencyVpammKeyCurrency0[k] == 0;
}
hook Sload MetaVifiHarness.Currency val _MetaVifi.currencies[KEY bytes32 id].vpammKey.currency0 {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(ghostMvCurrencyVpammKeyCurrency0[id] == val, "SAFE: binds the read to the vpAMM key's first token");
}
hook Sstore _MetaVifi.currencies[KEY bytes32 id].vpammKey.currency0 MetaVifiHarness.Currency val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvCurrencyVpammKeyCurrency0[id] = val;
}

persistent ghost mapping(bytes32 => MetaVifiHarness.Currency) ghostMvCurrencyVpammKeyCurrency1 {
    init_state axiom forall bytes32 k. ghostMvCurrencyVpammKeyCurrency1[k] == 0;
}
hook Sload MetaVifiHarness.Currency val _MetaVifi.currencies[KEY bytes32 id].vpammKey.currency1 {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(ghostMvCurrencyVpammKeyCurrency1[id] == val, "SAFE: binds the read to the vpAMM key's second token");
}
hook Sstore _MetaVifi.currencies[KEY bytes32 id].vpammKey.currency1 MetaVifiHarness.Currency val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvCurrencyVpammKeyCurrency1[id] = val;
}

// SAFE: the axioms restate the width of the uint24 field this ghost mirrors.
persistent ghost mapping(bytes32 => mathint) ghostMvCurrencyVpammKeyFee24 {
    init_state axiom forall bytes32 k. ghostMvCurrencyVpammKeyFee24[k] == 0;
    axiom forall bytes32 k. ghostMvCurrencyVpammKeyFee24[k] >= 0 && ghostMvCurrencyVpammKeyFee24[k] <= max_uint24;
}
hook Sload uint24 val _MetaVifi.currencies[KEY bytes32 id].vpammKey.fee {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(require_uint24(ghostMvCurrencyVpammKeyFee24[id]) == val, "SAFE: binds the read to the vpAMM key's fee");
}
hook Sstore _MetaVifi.currencies[KEY bytes32 id].vpammKey.fee uint24 val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvCurrencyVpammKeyFee24[id] = val;
}

// SAFE: the axioms restate the width of the int24 field this ghost mirrors.
persistent ghost mapping(bytes32 => mathint) ghostMvCurrencyVpammKeyTickSpacing24 {
    init_state axiom forall bytes32 k. ghostMvCurrencyVpammKeyTickSpacing24[k] == 0;
    axiom forall bytes32 k.
        ghostMvCurrencyVpammKeyTickSpacing24[k] >= MV_MIN_INT24()
        && ghostMvCurrencyVpammKeyTickSpacing24[k] <= MV_MAX_INT24();
}
hook Sload int24 val _MetaVifi.currencies[KEY bytes32 id].vpammKey.tickSpacing {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(ghostMvCurrencyVpammKeyTickSpacing24[id] == to_mathint(val),
        "SAFE: binds the read to the vpAMM key's tick spacing");
}
hook Sstore _MetaVifi.currencies[KEY bytes32 id].vpammKey.tickSpacing int24 val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvCurrencyVpammKeyTickSpacing24[id] = to_mathint(val);
}

persistent ghost mapping(bytes32 => address) ghostMvCurrencyVpammKeyHooks {
    init_state axiom forall bytes32 k. ghostMvCurrencyVpammKeyHooks[k] == 0;
}
hook Sload address val _MetaVifi.currencies[KEY bytes32 id].vpammKey.hooks {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(ghostMvCurrencyVpammKeyHooks[id] == val, "SAFE: binds the read to the vpAMM key's hook");
}
hook Sstore _MetaVifi.currencies[KEY bytes32 id].vpammKey.hooks address val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvCurrencyVpammKeyHooks[id] = val;
}

persistent ghost mapping(bytes32 => bool) ghostMvCurrencyFtIsCurrency0 {
    init_state axiom forall bytes32 k. ghostMvCurrencyFtIsCurrency0[k] == false;
}
hook Sload bool val _MetaVifi.currencies[KEY bytes32 id].ftIsCurrency0 {
    require(VALID_CURRENCY(id) || !val,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(ghostMvCurrencyFtIsCurrency0[id] == val, "SAFE: binds the read to the fiat token's side in the vpAMM key");
}
hook Sstore _MetaVifi.currencies[KEY bytes32 id].ftIsCurrency0 bool val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvCurrencyFtIsCurrency0[id] = val;
}

persistent ghost mapping(bytes32 => MetaVifiHarness.Currency) ghostMvCurrencySsammKeyCurrency0 {
    init_state axiom forall bytes32 k. ghostMvCurrencySsammKeyCurrency0[k] == 0;
}
hook Sload MetaVifiHarness.Currency val _MetaVifi.currencies[KEY bytes32 id].ssammKey.currency0 {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(ghostMvCurrencySsammKeyCurrency0[id] == val, "SAFE: binds the read to the ssAMM key's first token");
}
hook Sstore _MetaVifi.currencies[KEY bytes32 id].ssammKey.currency0 MetaVifiHarness.Currency val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvCurrencySsammKeyCurrency0[id] = val;
}

persistent ghost mapping(bytes32 => MetaVifiHarness.Currency) ghostMvCurrencySsammKeyCurrency1 {
    init_state axiom forall bytes32 k. ghostMvCurrencySsammKeyCurrency1[k] == 0;
}
hook Sload MetaVifiHarness.Currency val _MetaVifi.currencies[KEY bytes32 id].ssammKey.currency1 {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(ghostMvCurrencySsammKeyCurrency1[id] == val, "SAFE: binds the read to the ssAMM key's second token");
}
hook Sstore _MetaVifi.currencies[KEY bytes32 id].ssammKey.currency1 MetaVifiHarness.Currency val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvCurrencySsammKeyCurrency1[id] = val;
}

// SAFE: the axioms restate the width of the uint24 field this ghost mirrors.
persistent ghost mapping(bytes32 => mathint) ghostMvCurrencySsammKeyFee24 {
    init_state axiom forall bytes32 k. ghostMvCurrencySsammKeyFee24[k] == 0;
    axiom forall bytes32 k. ghostMvCurrencySsammKeyFee24[k] >= 0 && ghostMvCurrencySsammKeyFee24[k] <= max_uint24;
}
hook Sload uint24 val _MetaVifi.currencies[KEY bytes32 id].ssammKey.fee {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(require_uint24(ghostMvCurrencySsammKeyFee24[id]) == val, "SAFE: binds the read to the ssAMM key's fee");
}
hook Sstore _MetaVifi.currencies[KEY bytes32 id].ssammKey.fee uint24 val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvCurrencySsammKeyFee24[id] = val;
}

// SAFE: the axioms restate the width of the int24 field this ghost mirrors.
persistent ghost mapping(bytes32 => mathint) ghostMvCurrencySsammKeyTickSpacing24 {
    init_state axiom forall bytes32 k. ghostMvCurrencySsammKeyTickSpacing24[k] == 0;
    axiom forall bytes32 k.
        ghostMvCurrencySsammKeyTickSpacing24[k] >= MV_MIN_INT24()
        && ghostMvCurrencySsammKeyTickSpacing24[k] <= MV_MAX_INT24();
}
hook Sload int24 val _MetaVifi.currencies[KEY bytes32 id].ssammKey.tickSpacing {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(ghostMvCurrencySsammKeyTickSpacing24[id] == to_mathint(val),
        "SAFE: binds the read to the ssAMM key's tick spacing");
}
hook Sstore _MetaVifi.currencies[KEY bytes32 id].ssammKey.tickSpacing int24 val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvCurrencySsammKeyTickSpacing24[id] = to_mathint(val);
}

persistent ghost mapping(bytes32 => address) ghostMvCurrencySsammKeyHooks {
    init_state axiom forall bytes32 k. ghostMvCurrencySsammKeyHooks[k] == 0;
}
hook Sload address val _MetaVifi.currencies[KEY bytes32 id].ssammKey.hooks {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(ghostMvCurrencySsammKeyHooks[id] == val, "SAFE: binds the read to the ssAMM key's hook");
}
hook Sstore _MetaVifi.currencies[KEY bytes32 id].ssammKey.hooks address val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvCurrencySsammKeyHooks[id] = val;
}

persistent ghost mapping(bytes32 => address) ghostMvCurrencyRwaFiat {
    init_state axiom forall bytes32 k. ghostMvCurrencyRwaFiat[k] == 0;
}
hook Sload address val _MetaVifi.currencies[KEY bytes32 id].rwaFiat {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(ghostMvCurrencyRwaFiat[id] == val, "SAFE: binds the read to the Issuer's real world fiat token");
}
hook Sstore _MetaVifi.currencies[KEY bytes32 id].rwaFiat address val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvCurrencyRwaFiat[id] = val;
}

persistent ghost mapping(bytes32 => address) ghostMvCurrencyIssuer {
    init_state axiom forall bytes32 k. ghostMvCurrencyIssuer[k] == 0;
}
hook Sload address val _MetaVifi.currencies[KEY bytes32 id].issuer {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(ghostMvCurrencyIssuer[id] == val, "SAFE: binds the read to the Issuer");
}
hook Sstore _MetaVifi.currencies[KEY bytes32 id].issuer address val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvCurrencyIssuer[id] = val;
}

// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mapping(bytes32 => mathint) ghostMvCurrencyProvision256 {
    init_state axiom forall bytes32 k. ghostMvCurrencyProvision256[k] == 0;
    axiom forall bytes32 k. ghostMvCurrencyProvision256[k] >= 0 && ghostMvCurrencyProvision256[k] <= max_uint256;
}
hook Sload uint256 val _MetaVifi.currencies[KEY bytes32 id].provision {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(require_uint256(ghostMvCurrencyProvision256[id]) == val, "SAFE: binds the read to the genesis provision");
}
hook Sstore _MetaVifi.currencies[KEY bytes32 id].provision uint256 val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvCurrencyProvision256[id] = val;
}

// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mapping(bytes32 => mathint) ghostMvCurrencyPremium256 {
    init_state axiom forall bytes32 k. ghostMvCurrencyPremium256[k] == 0;
    axiom forall bytes32 k. ghostMvCurrencyPremium256[k] >= 0 && ghostMvCurrencyPremium256[k] <= max_uint256;
}
hook Sload uint256 val _MetaVifi.currencies[KEY bytes32 id].premium {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(require_uint256(ghostMvCurrencyPremium256[id]) == val, "SAFE: binds the read to the vpAMM opening price");
}
hook Sstore _MetaVifi.currencies[KEY bytes32 id].premium uint256 val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvCurrencyPremium256[id] = val;
}

// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mapping(bytes32 => mathint) ghostMvCurrencyBuffer256 {
    init_state axiom forall bytes32 k. ghostMvCurrencyBuffer256[k] == 0;
    axiom forall bytes32 k. ghostMvCurrencyBuffer256[k] >= 0 && ghostMvCurrencyBuffer256[k] <= max_uint256;
}
hook Sload uint256 val _MetaVifi.currencies[KEY bytes32 id].buffer {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(require_uint256(ghostMvCurrencyBuffer256[id]) == val, "SAFE: binds the read to the genesis headroom share");
}
hook Sstore _MetaVifi.currencies[KEY bytes32 id].buffer uint256 val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvCurrencyBuffer256[id] = val;
}

// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mapping(bytes32 => mathint) ghostMvCurrencyGamma256 {
    init_state axiom forall bytes32 k. ghostMvCurrencyGamma256[k] == 0;
    axiom forall bytes32 k. ghostMvCurrencyGamma256[k] >= 0 && ghostMvCurrencyGamma256[k] <= max_uint256;
}
hook Sload uint256 val _MetaVifi.currencies[KEY bytes32 id].gamma {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(require_uint256(ghostMvCurrencyGamma256[id]) == val, "SAFE: binds the read to the fee rate");
}
hook Sstore _MetaVifi.currencies[KEY bytes32 id].gamma uint256 val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvCurrencyGamma256[id] = val;
}

// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mapping(bytes32 => mathint) ghostMvCurrencyAlphaBps256 {
    init_state axiom forall bytes32 k. ghostMvCurrencyAlphaBps256[k] == 0;
    axiom forall bytes32 k. ghostMvCurrencyAlphaBps256[k] >= 0 && ghostMvCurrencyAlphaBps256[k] <= max_uint256;
}
hook Sload uint256 val _MetaVifi.currencies[KEY bytes32 id].alphaBps {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(require_uint256(ghostMvCurrencyAlphaBps256[id]) == val,
        "SAFE: binds the read to the vault's share of the fee");
}
hook Sstore _MetaVifi.currencies[KEY bytes32 id].alphaBps uint256 val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvCurrencyAlphaBps256[id] = val;
}

// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mapping(bytes32 => mathint) ghostMvCurrencyGenesisOr256 {
    init_state axiom forall bytes32 k. ghostMvCurrencyGenesisOr256[k] == 0;
    axiom forall bytes32 k. ghostMvCurrencyGenesisOr256[k] >= 0 && ghostMvCurrencyGenesisOr256[k] <= max_uint256;
}
hook Sload uint256 val _MetaVifi.currencies[KEY bytes32 id].genesisOr {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(require_uint256(ghostMvCurrencyGenesisOr256[id]) == val,
        "SAFE: binds the read to the reference rate at genesis");
}
hook Sstore _MetaVifi.currencies[KEY bytes32 id].genesisOr uint256 val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvCurrencyGenesisOr256[id] = val;
}

// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mapping(bytes32 => mathint) ghostMvCurrencySU256 {
    init_state axiom forall bytes32 k. ghostMvCurrencySU256[k] == 0;
    axiom forall bytes32 k. ghostMvCurrencySU256[k] >= 0 && ghostMvCurrencySU256[k] <= max_uint256;
}
hook Sload uint256 val _MetaVifi.currencies[KEY bytes32 id].sU {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(require_uint256(ghostMvCurrencySU256[id]) == val, "SAFE: binds the read to the currency's escrow");
}
hook Sstore _MetaVifi.currencies[KEY bytes32 id].sU uint256 val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvCurrencySU256[id] = val;
}

// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mapping(bytes32 => mathint) ghostMvCurrencyZF256 {
    init_state axiom forall bytes32 k. ghostMvCurrencyZF256[k] == 0;
    axiom forall bytes32 k. ghostMvCurrencyZF256[k] >= 0 && ghostMvCurrencyZF256[k] <= max_uint256;
}
hook Sload uint256 val _MetaVifi.currencies[KEY bytes32 id].zF {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(require_uint256(ghostMvCurrencyZF256[id]) == val, "SAFE: binds the read to the parked fiat token book");
}
hook Sstore _MetaVifi.currencies[KEY bytes32 id].zF uint256 val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvCurrencyZF256[id] = val;
}

// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mapping(bytes32 => mathint) ghostMvCurrencyZR256 {
    init_state axiom forall bytes32 k. ghostMvCurrencyZR256[k] == 0;
    axiom forall bytes32 k. ghostMvCurrencyZR256[k] >= 0 && ghostMvCurrencyZR256[k] <= max_uint256;
}
hook Sload uint256 val _MetaVifi.currencies[KEY bytes32 id].zR {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(require_uint256(ghostMvCurrencyZR256[id]) == val,
        "SAFE: binds the read to the parked redemption token book");
}
hook Sstore _MetaVifi.currencies[KEY bytes32 id].zR uint256 val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvCurrencyZR256[id] = val;
}

// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mapping(bytes32 => mathint) ghostMvCurrencyHU256 {
    init_state axiom forall bytes32 k. ghostMvCurrencyHU256[k] == 0;
    axiom forall bytes32 k. ghostMvCurrencyHU256[k] >= 0 && ghostMvCurrencyHU256[k] <= max_uint256;
}
hook Sload uint256 val _MetaVifi.currencies[KEY bytes32 id].hU {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(require_uint256(ghostMvCurrencyHU256[id]) == val, "SAFE: binds the read to the currency's hub");
}
hook Sstore _MetaVifi.currencies[KEY bytes32 id].hU uint256 val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvCurrencyHU256[id] = val;
}

// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mapping(bytes32 => mathint) ghostMvCurrencyQU256 {
    init_state axiom forall bytes32 k. ghostMvCurrencyQU256[k] == 0;
    axiom forall bytes32 k. ghostMvCurrencyQU256[k] >= 0 && ghostMvCurrencyQU256[k] <= max_uint256;
}
hook Sload uint256 val _MetaVifi.currencies[KEY bytes32 id].qU {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(require_uint256(ghostMvCurrencyQU256[id]) == val, "SAFE: binds the read to the vault's fee book");
}
hook Sstore _MetaVifi.currencies[KEY bytes32 id].qU uint256 val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvCurrencyQU256[id] = val;
}

// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mapping(bytes32 => mathint) ghostMvCurrencyBU256 {
    init_state axiom forall bytes32 k. ghostMvCurrencyBU256[k] == 0;
    axiom forall bytes32 k. ghostMvCurrencyBU256[k] >= 0 && ghostMvCurrencyBU256[k] <= max_uint256;
}
hook Sload uint256 val _MetaVifi.currencies[KEY bytes32 id].bU {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(require_uint256(ghostMvCurrencyBU256[id]) == val, "SAFE: binds the read to the Guarantor's fee book");
}
hook Sstore _MetaVifi.currencies[KEY bytes32 id].bU uint256 val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvCurrencyBU256[id] = val;
}

persistent ghost mapping(bytes32 => bool) ghostMvCurrencyTerminated {
    init_state axiom forall bytes32 k. ghostMvCurrencyTerminated[k] == false;
}
hook Sload bool val _MetaVifi.currencies[KEY bytes32 id].terminated {
    require(VALID_CURRENCY(id) || !val,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(ghostMvCurrencyTerminated[id] == val, "SAFE: binds the read to the currency's terminated flag");
}
hook Sstore _MetaVifi.currencies[KEY bytes32 id].terminated bool val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvCurrencyTerminated[id] = val;
}

// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mapping(bytes32 => mathint) ghostMvCurrencyLockedD256 {
    init_state axiom forall bytes32 k. ghostMvCurrencyLockedD256[k] == 0;
    axiom forall bytes32 k. ghostMvCurrencyLockedD256[k] >= 0 && ghostMvCurrencyLockedD256[k] <= max_uint256;
}
hook Sload uint256 val _MetaVifi.currencies[KEY bytes32 id].lockedD {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(require_uint256(ghostMvCurrencyLockedD256[id]) == val,
        "SAFE: binds the read to the claim rate fixed at termination");
}
hook Sstore _MetaVifi.currencies[KEY bytes32 id].lockedD uint256 val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvCurrencyLockedD256[id] = val;
}

persistent ghost mapping(bytes32 => MetaVifiHarness.Currency) ghostMvCurrencyVarqKeyCurrency0 {
    init_state axiom forall bytes32 k. ghostMvCurrencyVarqKeyCurrency0[k] == 0;
}
hook Sload MetaVifiHarness.Currency val _MetaVifi.currencies[KEY bytes32 id].varqKey.currency0 {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(ghostMvCurrencyVarqKeyCurrency0[id] == val, "SAFE: binds the read to the VARQ key's first token");
}
hook Sstore _MetaVifi.currencies[KEY bytes32 id].varqKey.currency0 MetaVifiHarness.Currency val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvCurrencyVarqKeyCurrency0[id] = val;
}

persistent ghost mapping(bytes32 => MetaVifiHarness.Currency) ghostMvCurrencyVarqKeyCurrency1 {
    init_state axiom forall bytes32 k. ghostMvCurrencyVarqKeyCurrency1[k] == 0;
}
hook Sload MetaVifiHarness.Currency val _MetaVifi.currencies[KEY bytes32 id].varqKey.currency1 {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(ghostMvCurrencyVarqKeyCurrency1[id] == val, "SAFE: binds the read to the VARQ key's second token");
}
hook Sstore _MetaVifi.currencies[KEY bytes32 id].varqKey.currency1 MetaVifiHarness.Currency val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvCurrencyVarqKeyCurrency1[id] = val;
}

// SAFE: the axioms restate the width of the uint24 field this ghost mirrors.
persistent ghost mapping(bytes32 => mathint) ghostMvCurrencyVarqKeyFee24 {
    init_state axiom forall bytes32 k. ghostMvCurrencyVarqKeyFee24[k] == 0;
    axiom forall bytes32 k. ghostMvCurrencyVarqKeyFee24[k] >= 0 && ghostMvCurrencyVarqKeyFee24[k] <= max_uint24;
}
hook Sload uint24 val _MetaVifi.currencies[KEY bytes32 id].varqKey.fee {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(require_uint24(ghostMvCurrencyVarqKeyFee24[id]) == val, "SAFE: binds the read to the VARQ key's fee");
}
hook Sstore _MetaVifi.currencies[KEY bytes32 id].varqKey.fee uint24 val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvCurrencyVarqKeyFee24[id] = val;
}

// SAFE: the axioms restate the width of the int24 field this ghost mirrors.
persistent ghost mapping(bytes32 => mathint) ghostMvCurrencyVarqKeyTickSpacing24 {
    init_state axiom forall bytes32 k. ghostMvCurrencyVarqKeyTickSpacing24[k] == 0;
    axiom forall bytes32 k.
        ghostMvCurrencyVarqKeyTickSpacing24[k] >= MV_MIN_INT24()
        && ghostMvCurrencyVarqKeyTickSpacing24[k] <= MV_MAX_INT24();
}
hook Sload int24 val _MetaVifi.currencies[KEY bytes32 id].varqKey.tickSpacing {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(ghostMvCurrencyVarqKeyTickSpacing24[id] == to_mathint(val),
        "SAFE: binds the read to the VARQ key's tick spacing");
}
hook Sstore _MetaVifi.currencies[KEY bytes32 id].varqKey.tickSpacing int24 val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvCurrencyVarqKeyTickSpacing24[id] = to_mathint(val);
}

persistent ghost mapping(bytes32 => address) ghostMvCurrencyVarqKeyHooks {
    init_state axiom forall bytes32 k. ghostMvCurrencyVarqKeyHooks[k] == 0;
}
hook Sload address val _MetaVifi.currencies[KEY bytes32 id].varqKey.hooks {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(ghostMvCurrencyVarqKeyHooks[id] == val, "SAFE: binds the read to the VARQ key's hook");
}
hook Sstore _MetaVifi.currencies[KEY bytes32 id].varqKey.hooks address val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvCurrencyVarqKeyHooks[id] = val;
}

// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mapping(bytes32 => mathint) ghostMvCurrencyXR256 {
    init_state axiom forall bytes32 k. ghostMvCurrencyXR256[k] == 0;
    axiom forall bytes32 k. ghostMvCurrencyXR256[k] >= 0 && ghostMvCurrencyXR256[k] <= max_uint256;
}
hook Sload uint256 val _MetaVifi.currencies[KEY bytes32 id].xR {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(require_uint256(ghostMvCurrencyXR256[id]) == val,
        "SAFE: binds the read to the redemption tokens in the core's vpAMM position");
}
hook Sstore _MetaVifi.currencies[KEY bytes32 id].xR uint256 val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvCurrencyXR256[id] = val;
}

// --- Per Currency Mappings ---

// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mathint ghostMvPausedUntilOfZero256 {
    init_state axiom ghostMvPausedUntilOfZero256 == 0;
    axiom ghostMvPausedUntilOfZero256 >= 0 && ghostMvPausedUntilOfZero256 <= max_uint256;
}
// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mapping(bytes32 => mathint) ghostMvPausedUntilOf256 {
    init_state axiom forall bytes32 k. ghostMvPausedUntilOf256[k] == 0;
    axiom forall bytes32 k. ghostMvPausedUntilOf256[k] >= 0 && ghostMvPausedUntilOf256[k] <= max_uint256;
}
// Key zero holds the copy of the global deadline that every currency's theta clock reads; no currency uses it.
hook Sload uint256 val _MetaVifi.pausedUntilOf[KEY bytes32 id] {
    if (id == to_bytes32(0)) {
        require(require_uint256(ghostMvPausedUntilOfZero256) == val,
            "SAFE: binds the read to the global pause deadline copy");
    } else {
        require(VALID_CURRENCY(id) || val == 0,
            "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
        require(require_uint256(ghostMvPausedUntilOf256[id]) == val,
            "SAFE: binds the read to the currency's pause deadline");
    }
}
hook Sstore _MetaVifi.pausedUntilOf[KEY bytes32 id] uint256 val {
    if (id == to_bytes32(0)) {
        ghostMvPausedUntilOfZero256 = val;
    } else {
        require(VALID_CURRENCY(id),
            "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
        ghostMvPausedUntilOf256[id] = val;
    }
}

// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mapping(bytes32 => mathint) ghostMvCosignedAtOf256 {
    init_state axiom forall bytes32 k. ghostMvCosignedAtOf256[k] == 0;
    axiom forall bytes32 k. ghostMvCosignedAtOf256[k] >= 0 && ghostMvCosignedAtOf256[k] <= max_uint256;
}
hook Sload uint256 val _MetaVifi.cosignedAtOf[KEY bytes32 id] {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(require_uint256(ghostMvCosignedAtOf256[id]) == val, "SAFE: binds the read to the currency's co-sign time");
}
hook Sstore _MetaVifi.cosignedAtOf[KEY bytes32 id] uint256 val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvCosignedAtOf256[id] = val;
}

// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mapping(bytes32 => mathint) ghostMvDefendSpentOf256 {
    init_state axiom forall bytes32 k. ghostMvDefendSpentOf256[k] == 0;
    axiom forall bytes32 k. ghostMvDefendSpentOf256[k] >= 0 && ghostMvDefendSpentOf256[k] <= max_uint256;
}
hook Sload uint256 val _MetaVifi.defendSpentOf[KEY bytes32 id] {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(require_uint256(ghostMvDefendSpentOf256[id]) == val,
        "SAFE: binds the read to the currency's defend spend in its window");
}
hook Sstore _MetaVifi.defendSpentOf[KEY bytes32 id] uint256 val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvDefendSpentOf256[id] = val;
}

// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mapping(bytes32 => mathint) ghostMvDefendWindowStartOf256 {
    init_state axiom forall bytes32 k. ghostMvDefendWindowStartOf256[k] == 0;
    axiom forall bytes32 k. ghostMvDefendWindowStartOf256[k] >= 0 && ghostMvDefendWindowStartOf256[k] <= max_uint256;
}
hook Sload uint256 val _MetaVifi.defendWindowStartOf[KEY bytes32 id] {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(require_uint256(ghostMvDefendWindowStartOf256[id]) == val,
        "SAFE: binds the read to the start of the currency's defend window");
}
hook Sstore _MetaVifi.defendWindowStartOf[KEY bytes32 id] uint256 val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvDefendWindowStartOf256[id] = val;
}

// NOTE: On the fixed code this ghost mirrors the forward fill's price pFwd, the premium limit's slot.
// SAFE: the axioms restate the width of the uint128 field this ghost mirrors.
persistent ghost mapping(bytes32 => mathint) ghostMvOtcPremiumLimit128 {
    init_state axiom forall bytes32 k. ghostMvOtcPremiumLimit128[k] == 0;
    axiom forall bytes32 k. ghostMvOtcPremiumLimit128[k] >= 0 && ghostMvOtcPremiumLimit128[k] <= max_uint128;
}
hook Sload uint128 val _MetaVifi.otcOf[KEY bytes32 id].pFwd {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(require_uint128(ghostMvOtcPremiumLimit128[id]) == val,
        "SAFE: binds the read to the currency's forward door price");
}
hook Sstore _MetaVifi.otcOf[KEY bytes32 id].pFwd uint128 val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvOtcPremiumLimit128[id] = val;
}

// SAFE: the axioms restate the width of the uint128 field this ghost mirrors.
persistent ghost mapping(bytes32 => mathint) ghostMvOtcFloorZF128 {
    init_state axiom forall bytes32 k. ghostMvOtcFloorZF128[k] == 0;
    axiom forall bytes32 k. ghostMvOtcFloorZF128[k] >= 0 && ghostMvOtcFloorZF128[k] <= max_uint128;
}
hook Sload uint128 val _MetaVifi.otcOf[KEY bytes32 id].floorZF {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(require_uint128(ghostMvOtcFloorZF128[id]) == val,
        "SAFE: binds the read to the currency's OTC floor on the parked fiat token book");
}
hook Sstore _MetaVifi.otcOf[KEY bytes32 id].floorZF uint128 val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvOtcFloorZF128[id] = val;
}

// SAFE: the axioms restate the width of the uint128 field this ghost mirrors.
persistent ghost mapping(bytes32 => mathint) ghostMvOtcFloorZR128 {
    init_state axiom forall bytes32 k. ghostMvOtcFloorZR128[k] == 0;
    axiom forall bytes32 k. ghostMvOtcFloorZR128[k] >= 0 && ghostMvOtcFloorZR128[k] <= max_uint128;
}
hook Sload uint128 val _MetaVifi.otcOf[KEY bytes32 id].floorZR {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(require_uint128(ghostMvOtcFloorZR128[id]) == val,
        "SAFE: binds the read to the currency's OTC floor on the parked redemption book");
}
hook Sstore _MetaVifi.otcOf[KEY bytes32 id].floorZR uint128 val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvOtcFloorZR128[id] = val;
}

// NOTE: The reverse fill's price pRev, a field the fixed code adds; a pin of the desk never set reads it with pFwd.
// SAFE: the axioms restate the width of the uint128 field this ghost mirrors.
persistent ghost mapping(bytes32 => mathint) ghostMvOtcPRev128 {
    init_state axiom forall bytes32 k. ghostMvOtcPRev128[k] == 0;
    axiom forall bytes32 k. ghostMvOtcPRev128[k] >= 0 && ghostMvOtcPRev128[k] <= max_uint128;
}
hook Sload uint128 val _MetaVifi.otcOf[KEY bytes32 id].pRev {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(require_uint128(ghostMvOtcPRev128[id]) == val,
        "SAFE: binds the read to the currency's reverse door price");
}
hook Sstore _MetaVifi.otcOf[KEY bytes32 id].pRev uint128 val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvOtcPRev128[id] = val;
}

// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mapping(bytes32 => mathint) ghostMvRentPerShare256 {
    init_state axiom forall bytes32 k. ghostMvRentPerShare256[k] == 0;
    axiom forall bytes32 k. ghostMvRentPerShare256[k] >= 0 && ghostMvRentPerShare256[k] <= max_uint256;
}
hook Sload uint256 val _MetaVifi.rentPerShare[KEY bytes32 id] {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(require_uint256(ghostMvRentPerShare256[id]) == val, "SAFE: binds the read to the currency's rent index");
}
hook Sstore _MetaVifi.rentPerShare[KEY bytes32 id] uint256 val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvRentPerShare256[id] = val;
}

// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mapping(bytes32 => mathint) ghostMvThetaMinOf256 {
    init_state axiom forall bytes32 k. ghostMvThetaMinOf256[k] == 0;
    axiom forall bytes32 k. ghostMvThetaMinOf256[k] >= 0 && ghostMvThetaMinOf256[k] <= max_uint256;
}
hook Sload uint256 val _MetaVifi.thetaMinOf[KEY bytes32 id] {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(require_uint256(ghostMvThetaMinOf256[id]) == val, "SAFE: binds the read to the currency's theta floor");
}
hook Sstore _MetaVifi.thetaMinOf[KEY bytes32 id] uint256 val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvThetaMinOf256[id] = val;
}

// SAFE: the axioms restate the width of the uint40 field this ghost mirrors.
persistent ghost mapping(bytes32 => mathint) ghostMvThetaClockBreachedAt40 {
    init_state axiom forall bytes32 k. ghostMvThetaClockBreachedAt40[k] == 0;
    axiom forall bytes32 k. ghostMvThetaClockBreachedAt40[k] >= 0 && ghostMvThetaClockBreachedAt40[k] <= max_uint40;
}
hook Sload uint40 val _MetaVifi.thetaClockOf[KEY bytes32 id].breachedAt {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(require_uint40(ghostMvThetaClockBreachedAt40[id]) == val,
        "SAFE: binds the read to the start of the currency's open breach record");
}
hook Sstore _MetaVifi.thetaClockOf[KEY bytes32 id].breachedAt uint40 val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvThetaClockBreachedAt40[id] = val;
}

// SAFE: the axioms restate the width of the uint40 field this ghost mirrors.
persistent ghost mapping(bytes32 => mathint) ghostMvThetaClockSince40 {
    init_state axiom forall bytes32 k. ghostMvThetaClockSince40[k] == 0;
    axiom forall bytes32 k. ghostMvThetaClockSince40[k] >= 0 && ghostMvThetaClockSince40[k] <= max_uint40;
}
hook Sload uint40 val _MetaVifi.thetaClockOf[KEY bytes32 id].since {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(require_uint40(ghostMvThetaClockSince40[id]) == val,
        "SAFE: binds the read to the start of the currency's current stretch");
}
hook Sstore _MetaVifi.thetaClockOf[KEY bytes32 id].since uint40 val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvThetaClockSince40[id] = val;
}

// SAFE: the axioms restate the width of the uint40 field this ghost mirrors.
persistent ghost mapping(bytes32 => mathint) ghostMvThetaClockHeldSince40 {
    init_state axiom forall bytes32 k. ghostMvThetaClockHeldSince40[k] == 0;
    axiom forall bytes32 k. ghostMvThetaClockHeldSince40[k] >= 0 && ghostMvThetaClockHeldSince40[k] <= max_uint40;
}
hook Sload uint40 val _MetaVifi.thetaClockOf[KEY bytes32 id].heldSince {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(require_uint40(ghostMvThetaClockHeldSince40[id]) == val,
        "SAFE: binds the read to the start of the currency's interrupted recovery");
}
hook Sstore _MetaVifi.thetaClockOf[KEY bytes32 id].heldSince uint40 val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvThetaClockHeldSince40[id] = val;
}

// SAFE: the axioms restate the width of the uint40 field this ghost mirrors.
persistent ghost mapping(bytes32 => mathint) ghostMvThetaClockBelowFor40 {
    init_state axiom forall bytes32 k. ghostMvThetaClockBelowFor40[k] == 0;
    axiom forall bytes32 k. ghostMvThetaClockBelowFor40[k] >= 0 && ghostMvThetaClockBelowFor40[k] <= max_uint40;
}
hook Sload uint40 val _MetaVifi.thetaClockOf[KEY bytes32 id].belowFor {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(require_uint40(ghostMvThetaClockBelowFor40[id]) == val,
        "SAFE: binds the read to the currency's seconds below the floor in ended stretches");
}
hook Sstore _MetaVifi.thetaClockOf[KEY bytes32 id].belowFor uint40 val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvThetaClockBelowFor40[id] = val;
}

// SAFE: the axioms restate the width of the uint40 field this ghost mirrors.
persistent ghost mapping(bytes32 => mathint) ghostMvThetaClockPausedFor40 {
    init_state axiom forall bytes32 k. ghostMvThetaClockPausedFor40[k] == 0;
    axiom forall bytes32 k. ghostMvThetaClockPausedFor40[k] >= 0 && ghostMvThetaClockPausedFor40[k] <= max_uint40;
}
hook Sload uint40 val _MetaVifi.thetaClockOf[KEY bytes32 id].pausedFor {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(require_uint40(ghostMvThetaClockPausedFor40[id]) == val,
        "SAFE: binds the read to the currency's paused seconds inside stretches below");
}
hook Sstore _MetaVifi.thetaClockOf[KEY bytes32 id].pausedFor uint40 val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvThetaClockPausedFor40[id] = val;
}

// SAFE: the axioms restate the width of the uint40 field this ghost mirrors.
persistent ghost mapping(bytes32 => mathint) ghostMvThetaClockPauseStartedAt40 {
    init_state axiom forall bytes32 k. ghostMvThetaClockPauseStartedAt40[k] == 0;
    axiom forall bytes32 k.
        ghostMvThetaClockPauseStartedAt40[k] >= 0
        && ghostMvThetaClockPauseStartedAt40[k] <= max_uint40;
}
hook Sload uint40 val _MetaVifi.thetaClockOf[KEY bytes32 id].pauseStartedAt {
    require(VALID_CURRENCY(id) || val == 0,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(require_uint40(ghostMvThetaClockPauseStartedAt40[id]) == val,
        "SAFE: binds the read to the start of the currency's unsettled pauses");
}
hook Sstore _MetaVifi.thetaClockOf[KEY bytes32 id].pauseStartedAt uint40 val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvThetaClockPauseStartedAt40[id] = val;
}

persistent ghost mapping(bytes32 => bool) ghostMvThetaClockBelow {
    init_state axiom forall bytes32 k. ghostMvThetaClockBelow[k] == false;
}
hook Sload bool val _MetaVifi.thetaClockOf[KEY bytes32 id].below {
    require(VALID_CURRENCY(id) || !val,
        "UNSAFE: an id outside the pinned currency ids is unregistered, so its row reads empty");
    require(ghostMvThetaClockBelow[id] == val, "SAFE: binds the read to the currency's below the floor flag");
}
hook Sstore _MetaVifi.thetaClockOf[KEY bytes32 id].below bool val {
    require(VALID_CURRENCY(id),
        "UNSAFE: no id outside the pinned currency ids is registered, so no door writes its row");
    ghostMvThetaClockBelow[id] = val;
}

// Every per currency mirror of the id is at its zero value, the row of a currency never registered.
definition MV_CURRENCY_ROW_EMPTY(bytes32 id) returns bool =
    ghostMvCurrencyFt[id] == 0
    && ghostMvCurrencyRt[id] == 0
    && ghostMvCurrencyRateSource[id] == 0
    && ghostMvCurrencyVpammKeyCurrency0[id] == 0
    && ghostMvCurrencyVpammKeyCurrency1[id] == 0
    && ghostMvCurrencyVpammKeyFee24[id] == 0
    && ghostMvCurrencyVpammKeyTickSpacing24[id] == 0
    && ghostMvCurrencyVpammKeyHooks[id] == 0
    && !ghostMvCurrencyFtIsCurrency0[id]
    && ghostMvCurrencySsammKeyCurrency0[id] == 0
    && ghostMvCurrencySsammKeyCurrency1[id] == 0
    && ghostMvCurrencySsammKeyFee24[id] == 0
    && ghostMvCurrencySsammKeyTickSpacing24[id] == 0
    && ghostMvCurrencySsammKeyHooks[id] == 0
    && ghostMvCurrencyRwaFiat[id] == 0
    && ghostMvCurrencyIssuer[id] == 0
    && ghostMvCurrencyProvision256[id] == 0
    && ghostMvCurrencyPremium256[id] == 0
    && ghostMvCurrencyBuffer256[id] == 0
    && ghostMvCurrencyGamma256[id] == 0
    && ghostMvCurrencyAlphaBps256[id] == 0
    && ghostMvCurrencyGenesisOr256[id] == 0
    && ghostMvCurrencySU256[id] == 0
    && ghostMvCurrencyZF256[id] == 0
    && ghostMvCurrencyZR256[id] == 0
    && ghostMvCurrencyHU256[id] == 0
    && ghostMvCurrencyQU256[id] == 0
    && ghostMvCurrencyBU256[id] == 0
    && !ghostMvCurrencyTerminated[id]
    && ghostMvCurrencyLockedD256[id] == 0
    && ghostMvCurrencyVarqKeyCurrency0[id] == 0
    && ghostMvCurrencyVarqKeyCurrency1[id] == 0
    && ghostMvCurrencyVarqKeyFee24[id] == 0
    && ghostMvCurrencyVarqKeyTickSpacing24[id] == 0
    && ghostMvCurrencyVarqKeyHooks[id] == 0
    && ghostMvCurrencyXR256[id] == 0
    && ghostMvPausedUntilOf256[id] == 0
    && ghostMvCosignedAtOf256[id] == 0
    && ghostMvDefendSpentOf256[id] == 0
    && ghostMvDefendWindowStartOf256[id] == 0
    && ghostMvOtcPremiumLimit128[id] == 0
    && ghostMvOtcFloorZF128[id] == 0
    && ghostMvOtcFloorZR128[id] == 0
    && ghostMvOtcPRev128[id] == 0
    && ghostMvRentPerShare256[id] == 0
    && ghostMvThetaMinOf256[id] == 0
    && ghostMvThetaClockBreachedAt40[id] == 0
    && ghostMvThetaClockSince40[id] == 0
    && ghostMvThetaClockHeldSince40[id] == 0
    && ghostMvThetaClockBelowFor40[id] == 0
    && ghostMvThetaClockPausedFor40[id] == 0
    && ghostMvThetaClockPauseStartedAt40[id] == 0
    && !ghostMvThetaClockBelow[id];
