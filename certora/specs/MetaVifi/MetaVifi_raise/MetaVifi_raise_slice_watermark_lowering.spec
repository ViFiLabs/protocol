// A raise lowers a watermark only below a trusted loss. Own file: by topic only; it could join raise_slice_hub_writedown.

import "../../shared/math.spec";
import "../../shared/tokens/erc20.spec";
import "../setup/waterfall/MetaVifi_waterfall_slice_venues.spec";
import "../setup/depth/MetaVifi_raise_slice_definitions.spec";

methods {
    function _MetaVifiRaise.aycMarked(address) external returns (uint256) envfree;
    function _MetaVifiRaise.admissionParams(address) external returns (DataTypes.AdmissionParams) envfree;
}

// MV-HL-215: a raise lowers a watermark only for a trusted loss, never under the live value.
// NOTE: As AycLib reads a venue, one with no fresh price but a principal of zero counts as trusted, worth zero.
rule hlMvARaiseLowersAWatermarkOnlyToATrustedLiveValue(env e, address venue) {
    mathint prior = _MetaVifiRaise.aycMarked(venue);
    DataTypes.AdmissionParams params = _MetaVifiRaise.admissionParams(venue);
    mathint priceTime = ghostWfVenuePriceTime[venue];
    // valuationInUSDC(), priceUpdatedAt(), then principal()
    bool fresh = ghostWfVenueAnswers[venue][to_bytes4(0xd3f6ed0f)]
        && ghostWfVenueAnswers[venue][to_bytes4(0xb11c4eec)]
        && priceTime <= e.block.timestamp && e.block.timestamp - priceTime <= params.maxAge;
    bool empty = ghostWfVenueAnswers[venue][to_bytes4(0xba5d3078)] && ghostWfVenuePrincipal[venue] == 0;
    bool trusted = fresh || empty;
    mathint live = fresh ? ghostWfVenueValue[venue] : 0;

    _MetaVifiRaise.raise(e);

    mathint lowered = _MetaVifiRaise.aycMarked(venue);
    assert(lowered <= prior && (lowered < prior => trusted && live < prior && lowered >= live),
        "a watermark falls only on a trusted loss and stops at the live value");
}
