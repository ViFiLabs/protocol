// OracleGate's storage mirrors, imported only through the scene's floor, which declares the alias _OracleGate.

// OracleGateStorage: s_states, followed at one currency id

persistent ghost bytes32 ghostOgCurrencyId;

// SCOPE: one symbolic currency id stands for any; mirrors follow its row only, other rows stay real: no sums over ids.
definition IS_PINNED_CURRENCY_OG(bytes32 id) returns bool = id == ghostOgCurrencyId;

// SAFE: the axioms restate the width of the uint64 field this ghost mirrors.
persistent ghost mathint ghostOgGuardBandBps64 {
    init_state axiom ghostOgGuardBandBps64 == 0;
    axiom ghostOgGuardBandBps64 >= 0 && ghostOgGuardBandBps64 <= max_uint64;
}

// SAFE: the axioms restate the width of the uint64 field this ghost mirrors.
persistent ghost mathint ghostOgGuardMoveBudgetBps64 {
    init_state axiom ghostOgGuardMoveBudgetBps64 == 0;
    axiom ghostOgGuardMoveBudgetBps64 >= 0 && ghostOgGuardMoveBudgetBps64 <= max_uint64;
}

// SAFE: the axioms restate the width of the uint64 field this ghost mirrors.
persistent ghost mathint ghostOgGuardTauO64 {
    init_state axiom ghostOgGuardTauO64 == 0;
    axiom ghostOgGuardTauO64 >= 0 && ghostOgGuardTauO64 <= max_uint64;
}

// SAFE: the axioms restate the width of the uint64 field this ghost mirrors.
persistent ghost mathint ghostOgGuardTauM64 {
    init_state axiom ghostOgGuardTauM64 == 0;
    axiom ghostOgGuardTauM64 >= 0 && ghostOgGuardTauM64 <= max_uint64;
}

// SAFE: the axioms restate the width of the uint64 field this ghost mirrors.
persistent ghost mathint ghostOgGuardTauStale64 {
    init_state axiom ghostOgGuardTauStale64 == 0;
    axiom ghostOgGuardTauStale64 >= 0 && ghostOgGuardTauStale64 <= max_uint64;
}

// SAFE: the axioms restate the width of the uint128 field this ghost mirrors.
persistent ghost mathint ghostOgAcceptedRate128 {
    init_state axiom ghostOgAcceptedRate128 == 0;
    axiom ghostOgAcceptedRate128 >= 0 && ghostOgAcceptedRate128 <= max_uint128;
}

// SAFE: the axioms restate the width of the uint64 field this ghost mirrors.
persistent ghost mathint ghostOgAcceptedAt64 {
    init_state axiom ghostOgAcceptedAt64 == 0;
    axiom ghostOgAcceptedAt64 >= 0 && ghostOgAcceptedAt64 <= max_uint64;
}

// SAFE: the axioms restate the width of the uint64 field this ghost mirrors.
persistent ghost mathint ghostOgAcceptedPublishedAt64 {
    init_state axiom ghostOgAcceptedPublishedAt64 == 0;
    axiom ghostOgAcceptedPublishedAt64 >= 0 && ghostOgAcceptedPublishedAt64 <= max_uint64;
}

// SAFE: the axioms restate the width of the uint64 field this ghost mirrors.
persistent ghost mathint ghostOgWindowEnd64 {
    init_state axiom ghostOgWindowEnd64 == 0;
    axiom ghostOgWindowEnd64 >= 0 && ghostOgWindowEnd64 <= max_uint64;
}

// SAFE: the axioms restate the width of the uint64 field this ghost mirrors.
persistent ghost mathint ghostOgMoveAccumBps64 {
    init_state axiom ghostOgMoveAccumBps64 == 0;
    axiom ghostOgMoveAccumBps64 >= 0 && ghostOgMoveAccumBps64 <= max_uint64;
}

hook Sload uint64 val _OracleGate.s_states[KEY bytes32 id].guard.bandBps {
    if (IS_PINNED_CURRENCY_OG(id)) {
        require(require_uint64(ghostOgGuardBandBps64) == val, "SAFE: binds the read to the currency's band");
    }
}

hook Sstore _OracleGate.s_states[KEY bytes32 id].guard.bandBps uint64 val {
    if (IS_PINNED_CURRENCY_OG(id)) {
        ghostOgGuardBandBps64 = val;
    }
}

hook Sload uint64 val _OracleGate.s_states[KEY bytes32 id].guard.moveBudgetBps {
    if (IS_PINNED_CURRENCY_OG(id)) {
        require(require_uint64(ghostOgGuardMoveBudgetBps64) == val,
            "SAFE: binds the read to the currency's move budget per window");
    }
}

hook Sstore _OracleGate.s_states[KEY bytes32 id].guard.moveBudgetBps uint64 val {
    if (IS_PINNED_CURRENCY_OG(id)) {
        ghostOgGuardMoveBudgetBps64 = val;
    }
}

hook Sload uint64 val _OracleGate.s_states[KEY bytes32 id].guard.tauO {
    if (IS_PINNED_CURRENCY_OG(id)) {
        require(require_uint64(ghostOgGuardTauO64) == val,
            "SAFE: binds the read to the currency's maximum observation age");
    }
}

hook Sstore _OracleGate.s_states[KEY bytes32 id].guard.tauO uint64 val {
    if (IS_PINNED_CURRENCY_OG(id)) {
        ghostOgGuardTauO64 = val;
    }
}

hook Sload uint64 val _OracleGate.s_states[KEY bytes32 id].guard.tauM {
    if (IS_PINNED_CURRENCY_OG(id)) {
        require(require_uint64(ghostOgGuardTauM64) == val, "SAFE: binds the read to the currency's move window length");
    }
}

hook Sstore _OracleGate.s_states[KEY bytes32 id].guard.tauM uint64 val {
    if (IS_PINNED_CURRENCY_OG(id)) {
        ghostOgGuardTauM64 = val;
    }
}

hook Sload uint64 val _OracleGate.s_states[KEY bytes32 id].guard.tauStale {
    if (IS_PINNED_CURRENCY_OG(id)) {
        require(require_uint64(ghostOgGuardTauStale64) == val, "SAFE: binds the read to the currency's staleness age");
    }
}

hook Sstore _OracleGate.s_states[KEY bytes32 id].guard.tauStale uint64 val {
    if (IS_PINNED_CURRENCY_OG(id)) {
        ghostOgGuardTauStale64 = val;
    }
}

hook Sload uint128 val _OracleGate.s_states[KEY bytes32 id].acceptedRate {
    if (IS_PINNED_CURRENCY_OG(id)) {
        require(require_uint128(ghostOgAcceptedRate128) == val, "SAFE: binds the read to the currency's accepted rate");
    }
}

hook Sstore _OracleGate.s_states[KEY bytes32 id].acceptedRate uint128 val {
    if (IS_PINNED_CURRENCY_OG(id)) {
        ghostOgAcceptedRate128 = val;
    }
}

hook Sload uint64 val _OracleGate.s_states[KEY bytes32 id].acceptedAt {
    if (IS_PINNED_CURRENCY_OG(id)) {
        require(require_uint64(ghostOgAcceptedAt64) == val,
            "SAFE: binds the read to the currency's last acceptance time");
    }
}

hook Sstore _OracleGate.s_states[KEY bytes32 id].acceptedAt uint64 val {
    if (IS_PINNED_CURRENCY_OG(id)) {
        ghostOgAcceptedAt64 = val;
    }
}

hook Sload uint64 val _OracleGate.s_states[KEY bytes32 id].acceptedPublishedAt {
    if (IS_PINNED_CURRENCY_OG(id)) {
        require(require_uint64(ghostOgAcceptedPublishedAt64) == val,
            "SAFE: binds the read to the signed time behind the accepted rate");
    }
}

hook Sstore _OracleGate.s_states[KEY bytes32 id].acceptedPublishedAt uint64 val {
    if (IS_PINNED_CURRENCY_OG(id)) {
        ghostOgAcceptedPublishedAt64 = val;
    }
}

hook Sload uint64 val _OracleGate.s_states[KEY bytes32 id].windowEnd {
    if (IS_PINNED_CURRENCY_OG(id)) {
        require(require_uint64(ghostOgWindowEnd64) == val,
            "SAFE: binds the read to the end of the currency's move window");
    }
}

hook Sstore _OracleGate.s_states[KEY bytes32 id].windowEnd uint64 val {
    if (IS_PINNED_CURRENCY_OG(id)) {
        ghostOgWindowEnd64 = val;
    }
}

hook Sload uint64 val _OracleGate.s_states[KEY bytes32 id].moveAccumBps {
    if (IS_PINNED_CURRENCY_OG(id)) {
        require(require_uint64(ghostOgMoveAccumBps64) == val,
            "SAFE: binds the read to the moves spent in the currency's window");
    }
}

hook Sstore _OracleGate.s_states[KEY bytes32 id].moveAccumBps uint64 val {
    if (IS_PINNED_CURRENCY_OG(id)) {
        ghostOgMoveAccumBps64 = val;
    }
}

// The fix chain's pending row: five of the six fields the fixes add to a currency's row, all but the reset flag.

// SAFE: the axioms restate the width of the uint128 field this ghost mirrors.
persistent ghost mathint ghostOgPendingRate128 {
    init_state axiom ghostOgPendingRate128 == 0;
    axiom ghostOgPendingRate128 >= 0 && ghostOgPendingRate128 <= max_uint128;
}

// SAFE: the axioms restate the width of the uint64 field this ghost mirrors.
persistent ghost mathint ghostOgPendingDeadline64 {
    init_state axiom ghostOgPendingDeadline64 == 0;
    axiom ghostOgPendingDeadline64 >= 0 && ghostOgPendingDeadline64 <= max_uint64;
}

// SAFE: the axioms restate the width of the uint64 field this ghost mirrors.
persistent ghost mathint ghostOgPendingPublishedAt64 {
    init_state axiom ghostOgPendingPublishedAt64 == 0;
    axiom ghostOgPendingPublishedAt64 >= 0 && ghostOgPendingPublishedAt64 <= max_uint64;
}

// SAFE: the axioms restate the width of the uint64 field this ghost mirrors.
persistent ghost mathint ghostOgPendingChargeWindowEnd64 {
    init_state axiom ghostOgPendingChargeWindowEnd64 == 0;
    axiom ghostOgPendingChargeWindowEnd64 >= 0 && ghostOgPendingChargeWindowEnd64 <= max_uint64;
}

// SAFE: the axioms restate the width of the uint32 field this ghost mirrors.
persistent ghost mathint ghostOgPendingChargeBps32 {
    init_state axiom ghostOgPendingChargeBps32 == 0;
    axiom ghostOgPendingChargeBps32 >= 0 && ghostOgPendingChargeBps32 <= max_uint32;
}

hook Sload uint128 val _OracleGate.s_states[KEY bytes32 id].pendingRate {
    if (IS_PINNED_CURRENCY_OG(id)) {
        require(require_uint128(ghostOgPendingRate128) == val, "SAFE: binds the read to the currency's pending rate");
    }
}

hook Sstore _OracleGate.s_states[KEY bytes32 id].pendingRate uint128 val {
    if (IS_PINNED_CURRENCY_OG(id)) {
        ghostOgPendingRate128 = val;
    }
}

hook Sload uint64 val _OracleGate.s_states[KEY bytes32 id].pendingDeadline {
    if (IS_PINNED_CURRENCY_OG(id)) {
        require(require_uint64(ghostOgPendingDeadline64) == val,
            "SAFE: binds the read to the pending print's deadline");
    }
}

hook Sstore _OracleGate.s_states[KEY bytes32 id].pendingDeadline uint64 val {
    if (IS_PINNED_CURRENCY_OG(id)) {
        ghostOgPendingDeadline64 = val;
    }
}

hook Sload uint64 val _OracleGate.s_states[KEY bytes32 id].pendingPublishedAt {
    if (IS_PINNED_CURRENCY_OG(id)) {
        require(require_uint64(ghostOgPendingPublishedAt64) == val,
            "SAFE: binds the read to the pending print's signed time");
    }
}

hook Sstore _OracleGate.s_states[KEY bytes32 id].pendingPublishedAt uint64 val {
    if (IS_PINNED_CURRENCY_OG(id)) {
        ghostOgPendingPublishedAt64 = val;
    }
}

hook Sload uint64 val _OracleGate.s_states[KEY bytes32 id].pendingChargeWindowEnd {
    if (IS_PINNED_CURRENCY_OG(id)) {
        require(require_uint64(ghostOgPendingChargeWindowEnd64) == val,
            "SAFE: binds the read to the pending charge's window");
    }
}

hook Sstore _OracleGate.s_states[KEY bytes32 id].pendingChargeWindowEnd uint64 val {
    if (IS_PINNED_CURRENCY_OG(id)) {
        ghostOgPendingChargeWindowEnd64 = val;
    }
}

hook Sload uint32 val _OracleGate.s_states[KEY bytes32 id].pendingChargeBps {
    if (IS_PINNED_CURRENCY_OG(id)) {
        require(require_uint32(ghostOgPendingChargeBps32) == val, "SAFE: binds the read to the pending print's charge");
    }
}

hook Sstore _OracleGate.s_states[KEY bytes32 id].pendingChargeBps uint32 val {
    if (IS_PINNED_CURRENCY_OG(id)) {
        ghostOgPendingChargeBps32 = val;
    }
}

// The newest signed time a rebind dropped, followed at every id: the rule on a print signed before registration reads
// a currency other than the pinned one.

// SAFE: the axioms restate the width of the uint64 field this ghost mirrors.
persistent ghost mapping(bytes32 => mathint) ghostOgDroppedPublishedAt64 {
    init_state axiom forall bytes32 id. ghostOgDroppedPublishedAt64[id] == 0;
    axiom forall bytes32 id. ghostOgDroppedPublishedAt64[id] >= 0 && ghostOgDroppedPublishedAt64[id] <= max_uint64;
}

hook Sload uint64 val _OracleGate.s_droppedPublishedAt[KEY bytes32 id] {
    require(require_uint64(ghostOgDroppedPublishedAt64[id]) == val,
        "SAFE: binds the read to the currency's dropped signed time");
}

hook Sstore _OracleGate.s_droppedPublishedAt[KEY bytes32 id] uint64 val {
    ghostOgDroppedPublishedAt64[id] = val;
}
