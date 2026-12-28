// A fill past the band after it, at the lowest desk fee. Own file: the timed-out reach's pinned witness.

import "MetaVifi_otc_slice_band_nav_after.spec";

// The band's scene, its witness pinned to the lowest fee at which the desk may post a price, so the fee rate is one
// constant.
override function otcBandScene(bytes32 ccy) {
    otcSliceScene(ccy);
    require(forall uint256 exitF. forall uint256 xR. forall uint256 yF. !ghostOtcSliceRootSolved(exitF, xR, yF, 0),
        "SAFE: the root is unsolved at a zero rate, as in the code");
    require(forall uint256 exitF. forall uint256 xR. forall uint256 yF. forall uint256 pR.
        pR != 0 => ghostOtcSliceRootSolved(exitF, xR, yF, pR),
        "SAFE: a nonzero rate is solved, as in the code");
    require(_OtcSlice.gammaOf(ccy) == OTC_MIN_GAMMA(), "SCOPE: the witness pinned to the lowest desk fee");
}

use rule rcMvAFillWithinTheBandItReadCanSitPastTheBandAfterIt;
