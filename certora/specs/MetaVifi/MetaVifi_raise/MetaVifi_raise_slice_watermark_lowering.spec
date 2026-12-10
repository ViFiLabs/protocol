// A raise lowers a watermark only below a trusted loss. Own file: by topic only; it could join raise_slice_capacity_total.

import "../../shared/math.spec";
import "../../shared/tokens/erc20.spec";
import "../setup/waterfall/MetaVifi_waterfall_slice_venues.spec";
import "../setup/depth/MetaVifi_raise_slice_definitions.spec";

methods {
    function _MetaVifiRaise.aycMarked(address) external returns (uint256) envfree;
    function _MetaVifiRaise.admissionParams(address) external returns (DataTypes.AdmissionParams) envfree;
}

// MV-UT-90: a raise lowers a venue's watermark only below a trusted loss, and never under its live value.
rule utMvARaiseLowersAWatermarkOnlyToATrustedLiveValue(env e, address venue) {
    mathint prior = _MetaVifiRaise.aycMarked(venue);
    DataTypes.AdmissionParams params = _MetaVifiRaise.admissionParams(venue);
    mathint priceTime = ghostWfVenuePriceTime[venue];
    mathint live = ghostWfVenueValue[venue];
    bool trusted = priceTime <= e.block.timestamp && e.block.timestamp - priceTime <= params.maxAge;

    _MetaVifiRaise.raise(e);

    mathint lowered = _MetaVifiRaise.aycMarked(venue);
    assert(lowered <= prior && (lowered < prior => trusted && live < prior && lowered >= live),
        "a watermark falls only on a trusted loss and stops at the live value");
}
