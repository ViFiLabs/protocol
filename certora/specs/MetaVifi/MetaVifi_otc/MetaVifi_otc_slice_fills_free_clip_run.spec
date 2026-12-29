// Entry file for six OTC fill rules that timed out, the band clips answered free. Own file: that answer.

import "MetaVifi_otc_slice.spec";

methods {
    // SAFE: both clips return at most the fill they are asked to size, so any such fill covers their answer
    function OtcLib._clipForward(OtcLib.Standing memory, uint256, uint256, uint256 asked) internal
        returns (uint256) => otcSliceFillsClipFreeCVL(asked);
    function OtcLib._clipReverse(OtcLib.Standing memory, uint256, uint256 asked) internal
        returns (uint256) => otcSliceFillsClipFreeCVL(asked);
}

// A clip's answer: any fill up to the one it is asked to size, as in otc_slice_exact_out_bounds_free_clip.conf.
function otcSliceFillsClipFreeCVL(uint256 asked) returns uint256 {
    uint256 filled;
    require(filled <= asked, "SAFE: a clip fills at most what it is asked");
    return filled;
}

// NOTE: Each rule as written; only the clips change. Each one timed out at 75 min in its own conf.
// MV-HL-172, 173, 175 and 176 had the rule Verified there, with only the vacuity check open at the cap; MV-HL-177
// and 178 had no leaf. A free clip covers every fill the real clip returns, so an assert Verified here holds for the
// code. A vacuity check passing here shows a path with some fill up to the one asked, which the real clip may not
// return, so it is read as that path alone. MV-HL-172a/b, 173a/b, 175a/b and 176a/b are those four rules' other
// asserts, split out one per rule.
use rule hlMvForwardFillBooksExactlyItsFill;
use rule hlMvAForwardFillKeepsBothSuppliesAndThePoolsRtBook;
use rule hlMvAForwardFillLowersTheParkedFiatByWhatItDelivers;
use rule hlMvReverseFillBooksExactlyItsFill;
use rule hlMvAReverseFillKeepsBothSuppliesAndThePoolsRtBook;
use rule hlMvAReverseFillRaisesTheParkedFiatByWhatItFills;
use rule hlMvForwardExactOutFillReturnsItsExcess;
use rule hlMvAnExactOutForwardFillKeepsBothSuppliesAndThePoolsRtBook;
use rule hlMvAnExactOutForwardFillRaisesTheHubAndFeeBooksByItsFill;
use rule hlMvReverseExactOutFillReturnsItsExcess;
use rule hlMvAnExactOutReverseFillKeepsBothSuppliesAndThePoolsRtBook;
use rule hlMvAnExactOutReverseFillRaisesTheParkedFiatByWhatItFills;
use rule hlMvForwardFillKeepsTheParkedFiatOverItsFloor;
use rule hlMvForwardFillAccruesTheGuarantorsShare;
