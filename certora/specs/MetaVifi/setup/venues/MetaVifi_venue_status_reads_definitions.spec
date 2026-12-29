// The setup of the venue status reads spec, which imports this file: the status scene's own setup, and mirrors of
// the first stand-in's watermark, maximum price age and exposure cap, which the read takes from the registry.

import "MetaVifi_venue_status_read_dispatch.spec";

// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mapping(address => mathint) ghostMvVenueStatusMarked256 {
    axiom forall address k. ghostMvVenueStatusMarked256[k] >= 0 && ghostMvVenueStatusMarked256[k] <= max_uint256;
}

// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mapping(address => mathint) ghostMvVenueStatusMaxAge256 {
    axiom forall address k. ghostMvVenueStatusMaxAge256[k] >= 0 && ghostMvVenueStatusMaxAge256[k] <= max_uint256;
}

// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mapping(address => mathint) ghostMvVenueStatusCap256 {
    axiom forall address k. ghostMvVenueStatusCap256[k] >= 0 && ghostMvVenueStatusCap256[k] <= max_uint256;
}

hook Sload uint256 val _AycStatus.aycMarked[KEY address venue] {
    require(require_uint256(ghostMvVenueStatusMarked256[venue]) == val, "SAFE: binds the read to the stored watermark");
}

hook Sload uint256 val _AycStatus.ayc.params[KEY address venue].maxAge {
    require(require_uint256(ghostMvVenueStatusMaxAge256[venue]) == val, "SAFE: binds the read to the stored age");
}

hook Sload uint256 val _AycStatus.ayc.params[KEY address venue].exposureCap {
    require(require_uint256(ghostMvVenueStatusCap256[venue]) == val, "SAFE: binds the read to the stored cap");
}

// The first stand-in's read at its state s is fresh: both views answer and its price time is not past the block
// and within its maximum age.
function mvVenueStatusFirstReadsFresh(env e, uint256 s) returns bool {
    mathint t = _AycVenueA.priceUpdatedAtAt(s);
    return !_AycVenueA.refusesValuationAt(s) && !_AycVenueA.refusesPriceUpdatedAtAt(s) && t <= e.block.timestamp
        && e.block.timestamp - t <= ghostMvVenueStatusMaxAge256[_AycVenueA];
}

// The first stand-in's principal answers zero at its state s.
function mvVenueStatusFirstPrincipalAnswersZero(uint256 s) returns bool {
    return !_AycVenueA.refusesPrincipalAt(s) && _AycVenueA.principalAt(s) == 0;
}
