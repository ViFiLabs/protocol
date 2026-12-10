// The setup of the venue slice's mark backing spec, which imports this file: the mark parts' setup (its maxAge
// mirror), a mirror of each venue's exposureCap, the books' views, and each stand-in's term in the mark's backing.

import "MetaVifi_venue_slice_mark_parts_definitions.spec";

methods {
    function _WaterfallMark.hubOf(bytes32) external returns (uint256) envfree;
    function _WaterfallMark.vaultFeeOf(bytes32) external returns (uint256) envfree;
    function _WaterfallMark.rentOf(bytes32) external returns (uint256) envfree;
    function _WaterfallMark.escrowOf(bytes32) external returns (uint256) envfree;
}

// SAFE: the axioms restate the width of the uint256 field this ghost mirrors.
persistent ghost mapping(address => mathint) ghostMvVenueSliceExposureCap256 {
    axiom forall address k. ghostMvVenueSliceExposureCap256[k] >= 0
        && ghostMvVenueSliceExposureCap256[k] <= max_uint256;
}

hook Sload uint256 val _WaterfallMark.ayc.params[KEY address venue].exposureCap {
    require(require_uint256(ghostMvVenueSliceExposureCap256[venue]) == val, "SAFE: binds the read to the stored cap");
}

hook Sstore _WaterfallMark.ayc.params[KEY address venue].exposureCap uint256 val {
    ghostMvVenueSliceExposureCap256[venue] = val;
}

// A trusted read's term, as AycLib.readState returns it: the live value, held at the watermark for a zero-cap venue.
function mvVenueSliceTrustedTerm(address venue, mathint live) returns mathint {
    mathint marked = _WaterfallMark.watermarkOf(venue);
    return ghostMvVenueSliceExposureCap256[venue] == 0 && live > marked ? marked : live;
}

// The first stand-in's term in the backing at its state s: its trusted read's term, else its watermark.
function mvVenueSliceTermA(env e, uint256 s) returns mathint {
    return mvVenueSliceFirstReadsTrusted(e, s) ? mvVenueSliceTrustedTerm(_AycVenueA, _AycVenueA.valuationAt(s))
        : to_mathint(_WaterfallMark.watermarkOf(_AycVenueA));
}

// The second stand-in's term: the same read on its own views.
function mvVenueSliceTermB(env e, uint256 s) returns mathint {
    mathint t = _AycVenueB.priceUpdatedAtAt(s);
    bool trusted = !_AycVenueB.refusesValuationAt(s) && !_AycVenueB.refusesPriceUpdatedAtAt(s) && t <= e.block.timestamp
        && e.block.timestamp - t <= ghostMvVenueSliceMaxAge256[_AycVenueB];
    return trusted ? mvVenueSliceTrustedTerm(_AycVenueB, _AycVenueB.valuationAt(s))
        : to_mathint(_WaterfallMark.watermarkOf(_AycVenueB));
}

// A currency's four books, the loss step's escrow term (WaterfallLib._escrow).
function mvVenueSliceBooks(bytes32 id) returns mathint {
    return _WaterfallMark.escrowOf(id) + _WaterfallMark.hubOf(id) + _WaterfallMark.vaultFeeOf(id)
        + _WaterfallMark.rentOf(id);
}

// Every book of the currency is at least its value before.
function mvVenueSliceBooksKept(bytes32 id, uint256 sU, uint256 hU, uint256 qU, uint256 bU) returns bool {
    return _WaterfallMark.escrowOf(id) >= sU && _WaterfallMark.hubOf(id) >= hU && _WaterfallMark.vaultFeeOf(id) >= qU
        && _WaterfallMark.rentOf(id) >= bU;
}
