// Each venue's gas caps, gain rate cap and rounding record, and the registry's rounding totals and pending gain.

import "../core/MetaVifi_storage.spec";

// The gas a venue's read call may use.
// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mapping(address => mathint) ghostMvAycParamsReadGas256 {
    init_state axiom forall address k. ghostMvAycParamsReadGas256[k] == 0;
    axiom forall address k. ghostMvAycParamsReadGas256[k] >= 0 && ghostMvAycParamsReadGas256[k] <= max_uint256;
}
hook Sload uint256 val _MetaVifi.ayc.params[KEY address venue].readGas {
    require(require_uint256(ghostMvAycParamsReadGas256[venue]) == val,
        "SAFE: binds the read to the venue's read gas cap");
}
hook Sstore _MetaVifi.ayc.params[KEY address venue].readGas uint256 val {
    ghostMvAycParamsReadGas256[venue] = val;
}

// The gas a venue's deposit or withdrawal may use.
// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mapping(address => mathint) ghostMvAycParamsWriteGas256 {
    init_state axiom forall address k. ghostMvAycParamsWriteGas256[k] == 0;
    axiom forall address k. ghostMvAycParamsWriteGas256[k] >= 0 && ghostMvAycParamsWriteGas256[k] <= max_uint256;
}
hook Sload uint256 val _MetaVifi.ayc.params[KEY address venue].writeGas {
    require(require_uint256(ghostMvAycParamsWriteGas256[venue]) == val,
        "SAFE: binds the read to the venue's write gas cap");
}
hook Sstore _MetaVifi.ayc.params[KEY address venue].writeGas uint256 val {
    ghostMvAycParamsWriteGas256[venue] = val;
}

// The fastest gain a venue may report, in bps of its base a year.
// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mapping(address => mathint) ghostMvAycParamsMaxGainRateBps256 {
    init_state axiom forall address k. ghostMvAycParamsMaxGainRateBps256[k] == 0;
    axiom forall address k. ghostMvAycParamsMaxGainRateBps256[k] >= 0
        && ghostMvAycParamsMaxGainRateBps256[k] <= max_uint256;
}
hook Sload uint256 val _MetaVifi.ayc.params[KEY address venue].maxGainRateBps {
    require(require_uint256(ghostMvAycParamsMaxGainRateBps256[venue]) == val,
        "SAFE: binds the read to the venue's admitted gain rate");
}
hook Sstore _MetaVifi.ayc.params[KEY address venue].maxGainRateBps uint256 val {
    ghostMvAycParamsMaxGainRateBps256[venue] = val;
}

// The most a venue's quote rounding may lose.
// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mapping(address => mathint) ghostMvAycRoundingBound256 {
    init_state axiom forall address k. ghostMvAycRoundingBound256[k] == 0;
    axiom forall address k. ghostMvAycRoundingBound256[k] >= 0 && ghostMvAycRoundingBound256[k] <= max_uint256;
}
hook Sload uint256 val _MetaVifi.ayc.roundingBound[KEY address venue] {
    require(require_uint256(ghostMvAycRoundingBound256[venue]) == val,
        "SAFE: binds the read to the venue's rounding bound");
}
hook Sstore _MetaVifi.ayc.roundingBound[KEY address venue] uint256 val {
    ghostMvAycRoundingBound256[venue] = val;
}

// Whether a listed venue has received a deposit.
persistent ghost mapping(address => bool) ghostMvAycRoundingCovered {
    init_state axiom forall address k. !ghostMvAycRoundingCovered[k];
}
hook Sload bool val _MetaVifi.ayc.roundingCovered[KEY address venue] {
    require(ghostMvAycRoundingCovered[venue] == val, "SAFE: binds the read to the venue's covered flag");
}
hook Sstore _MetaVifi.ayc.roundingCovered[KEY address venue] bool val {
    ghostMvAycRoundingCovered[venue] = val;
}

// The sum of the rounding bounds of the funded, listed venues.
// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mathint ghostMvAycRoundingLiability256 {
    init_state axiom ghostMvAycRoundingLiability256 == 0;
    axiom ghostMvAycRoundingLiability256 >= 0 && ghostMvAycRoundingLiability256 <= max_uint256;
}
hook Sload uint256 val _MetaVifi.ayc.roundingLiability {
    require(require_uint256(ghostMvAycRoundingLiability256) == val, "SAFE: binds the read to the rounding liability");
}
hook Sstore _MetaVifi.ayc.roundingLiability uint256 val {
    ghostMvAycRoundingLiability256 = val;
}

// The buffer held back from the float for quote rounding.
// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mathint ghostMvAycRoundingReserve256 {
    init_state axiom ghostMvAycRoundingReserve256 == 0;
    axiom ghostMvAycRoundingReserve256 >= 0 && ghostMvAycRoundingReserve256 <= max_uint256;
}
hook Sload uint256 val _MetaVifi.ayc.roundingReserve {
    require(require_uint256(ghostMvAycRoundingReserve256) == val, "SAFE: binds the read to the rounding reserve");
}
hook Sstore _MetaVifi.ayc.roundingReserve uint256 val {
    ghostMvAycRoundingReserve256 = val;
}

// The venue gain paid out and waiting for the next mark.
// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mathint ghostMvAycPendingGain256 {
    init_state axiom ghostMvAycPendingGain256 == 0;
    axiom ghostMvAycPendingGain256 >= 0 && ghostMvAycPendingGain256 <= max_uint256;
}
hook Sload uint256 val _MetaVifi.ayc.pendingGain {
    require(require_uint256(ghostMvAycPendingGain256) == val, "SAFE: binds the read to the pending venue gain");
}
hook Sstore _MetaVifi.ayc.pendingGain uint256 val {
    ghostMvAycPendingGain256 = val;
}
