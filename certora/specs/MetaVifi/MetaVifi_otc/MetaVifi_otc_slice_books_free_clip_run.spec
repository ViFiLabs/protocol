// Entry file for three OTC book rules that timed out, the band clips answered free. Own file: that answer.

import "MetaVifi_otc_slice.spec";

methods {
    // SAFE: both clips return at most the fill they are asked to size, so any such fill covers their answer
    function OtcLib._clipForward(OtcLib.Standing memory, uint256, uint256, uint256 asked) internal
        returns (uint256) => otcSliceBooksClipFreeCVL(asked);
    function OtcLib._clipReverse(OtcLib.Standing memory, uint256, uint256 asked) internal
        returns (uint256) => otcSliceBooksClipFreeCVL(asked);
}

// A clip's answer: any fill up to the one it is asked to size, as in otc_slice_fills_free_clip.conf.
function otcSliceBooksClipFreeCVL(uint256 asked) returns uint256 {
    uint256 filled;
    require(filled <= asked, "SAFE: a clip fills at most what it is asked");
    return filled;
}

// NOTE: Each rule as written; only the clips change. Each one timed out at 75 min with no leaf.
// A free clip covers every fill the real clip returns, so an assert Verified here holds for the code.
use rule hlMvReverseFillLowersTheHubByItsGrossDollars;
use rule hlMvAFillRaisesTheFeeBooksByExactlyItsFee;
use rule hlMvAFillNeverLowersTheRentIndex;
