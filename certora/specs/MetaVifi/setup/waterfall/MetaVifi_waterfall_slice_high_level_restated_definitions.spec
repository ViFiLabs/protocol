// The principal model, pending getter and write-off bound of the MetaVifi waterfall slice high level spec.
import "MetaVifi_waterfall_slice_high_level_definitions.spec";
import "MetaVifi_waterfall_slice_principal.spec";

methods {
    function _WaterfallMark.pendingGainOf() external returns (uint256) envfree;
}

// The watermark falls, from the given values before the mark, of the distinct venues in the first three slots of the
// venue list whose principal reads zero: only such a venue can be emptied, so only it can take a write-off.
function mvWaterfallZeroPrincipalFalls(mathint w0, mathint w1, mathint w2) returns mathint {
    uint256 m = _WaterfallMark.venueCount();
    address v0 = _WaterfallMark.venueAt(0);
    address v1 = _WaterfallMark.venueAt(1);
    address v2 = _WaterfallMark.venueAt(2);
    mathint a0 = _WaterfallMark.watermarkOf(v0);
    mathint a1 = _WaterfallMark.watermarkOf(v1);
    mathint a2 = _WaterfallMark.watermarkOf(v2);
    mathint f0 = (m > 0 && wfVenuePrincipalCVL(v0) == 0 && w0 > a0) ? w0 - a0 : 0;
    mathint f1 = (m > 1 && v1 != v0 && wfVenuePrincipalCVL(v1) == 0 && w1 > a1) ? w1 - a1 : 0;
    mathint f2 = (m > 2 && v2 != v0 && v2 != v1 && wfVenuePrincipalCVL(v2) == 0 && w2 > a2) ? w2 - a2 : 0;
    return f0 + f1 + f2;
}
