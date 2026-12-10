// The venue slice's freeze clock, mirrored: the registry's silentSince per venue, which a mark stamps at a venue's
// first silent mark and clears once the venue reads again. Every read of the field is bound to the ghost and every
// write copied into it, so a rule reads the clock before and after a mark; the harness keeps no view of it.

// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mapping(address => mathint) ghostMvVenueSliceSilentSince256 {
    axiom forall address k. ghostMvVenueSliceSilentSince256[k] >= 0
        && ghostMvVenueSliceSilentSince256[k] <= max_uint256;
}

hook Sload uint256 val _WaterfallMark.ayc.silentSince[KEY address venue] {
    require(require_uint256(ghostMvVenueSliceSilentSince256[venue]) == val, "SAFE: binds the read to the stored clock");
}

hook Sstore _WaterfallMark.ayc.silentSince[KEY address venue] uint256 val {
    ghostMvVenueSliceSilentSince256[venue] = val;
}
