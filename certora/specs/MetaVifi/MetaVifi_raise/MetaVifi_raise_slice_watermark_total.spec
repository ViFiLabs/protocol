// With nothing written off, a raise's own cuts lower watermarks by no more than it realized. Own file: by topic only.

import "../../shared/math.spec";
import "../../shared/tokens/erc20.spec";
import "../setup/waterfall/MetaVifi_waterfall_slice_venues.spec";
import "../setup/depth/MetaVifi_raise_slice_write_off_record.spec";

methods {
    function _MetaVifiRaise.aycMarked(address) external returns (uint256) envfree;
}

// MV-HL-216: where nothing is written off, a raise's own watermark cuts never exceed what it realized.
// NOTE: The cuts are added up over any three venues.
// UNSAFE: a close the raise forces writes nothing here; its final mark can lower the watermarks further
rule hlMvARaiseLowersTheWatermarksByNoMoreThanItRealized(env e, address v0, address v1, address v2) {
    bool distinct = v0 != v1 && v0 != v2 && v1 != v2;
    mathint prior0 = _MetaVifiRaise.aycMarked(v0);
    mathint prior1 = _MetaVifiRaise.aycMarked(v1);
    mathint prior2 = _MetaVifiRaise.aycMarked(v2);
    ghostRaiseSliceWroteOff = false;

    uint256 realized;
    uint256 unmet;
    realized, unmet = _MetaVifiRaise.raise(e);

    mathint after0 = _MetaVifiRaise.aycMarked(v0);
    mathint after1 = _MetaVifiRaise.aycMarked(v1);
    mathint after2 = _MetaVifiRaise.aycMarked(v2);
    mathint fall = (prior0 - after0) + (prior1 - after1) + (prior2 - after2);
    assert(distinct && !ghostRaiseSliceWroteOff => fall <= realized,
        "with no write-off, the marks drop in sum by at most what was placed");
}
