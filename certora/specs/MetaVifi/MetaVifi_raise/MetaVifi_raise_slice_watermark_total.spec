// A raise lowers watermarks by no more than it realized. Own file: by topic only; it could join raise_slice_capacity_total.

import "../../shared/math.spec";
import "../../shared/tokens/erc20.spec";
import "../setup/waterfall/MetaVifi_waterfall_slice_venues.spec";
import "../setup/depth/MetaVifi_raise_slice_definitions.spec";

methods {
    function _MetaVifiRaise.aycMarked(address) external returns (uint256) envfree;
}

// MV-UT-91: a raise's write-down lowers any three venues' watermarks, in sum, by no more than it realized.
rule utMvARaiseLowersTheWatermarksByNoMoreThanItRealized(env e, address v0, address v1, address v2) {
    bool distinct = v0 != v1 && v0 != v2 && v1 != v2;
    mathint prior0 = _MetaVifiRaise.aycMarked(v0);
    mathint prior1 = _MetaVifiRaise.aycMarked(v1);
    mathint prior2 = _MetaVifiRaise.aycMarked(v2);

    uint256 realized;
    uint256 unmet;
    realized, unmet = _MetaVifiRaise.raise(e);

    mathint after0 = _MetaVifiRaise.aycMarked(v0);
    mathint after1 = _MetaVifiRaise.aycMarked(v1);
    mathint after2 = _MetaVifiRaise.aycMarked(v2);
    mathint fall = (prior0 - after0) + (prior1 - after1) + (prior2 - after2);
    assert(distinct => fall <= realized, "the marks drop in sum by at most what was placed");
}
