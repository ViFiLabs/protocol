// The total liquid capacity sums every currency's. Own file: by topic only; it could join raise_slice_hub_writedown.

import "../../shared/math.spec";
import "../../shared/tokens/erc20.spec";
import "../setup/waterfall/MetaVifi_waterfall_slice_venues.spec";
import "../setup/depth/MetaVifi_raise_slice_definitions.spec";

methods {
    // The core's own registry getter, which refuses a slot past the end, unlike the harness's currencyAt
    function _MetaVifiRaise.currencyIds(uint256) external returns (bytes32) envfree;
}

// MV-UT-81: the total liquid capacity is the sum of every registered currency's liquid capacity.
rule utMvTheCapacityTotalSumsTheRegistry() {
    bytes32 c0 = _MetaVifiRaise.currencyIds@withrevert(0);
    bool has0 = !lastReverted;
    bytes32 c1 = _MetaVifiRaise.currencyIds@withrevert(1);
    bool has1 = !lastReverted;
    bytes32 c2 = _MetaVifiRaise.currencyIds@withrevert(2);
    bool has2 = !lastReverted;
    mathint cap0 = _MetaVifiRaise.liquidCapacity(c0);
    mathint cap1 = _MetaVifiRaise.liquidCapacity(c1);
    mathint cap2 = _MetaVifiRaise.liquidCapacity(c2);

    uint256 total = _MetaVifiRaise.liquidCapacityTotal();

    assert(total == (has0 ? cap0 : 0) + (has1 ? cap1 : 0) + (has2 ? cap2 : 0),
        "the total adds each listed slot's capacity once");
}
