// Entry file for the exact-out bounds and the forward fee split, the band clips answered free. Own file: that answer.

import "MetaVifi_otc_slice_exact_out_bounds.spec";

methods {
    // SAFE: both clips return at most the fill they are asked to size, so any such fill covers their answer
    function OtcLib._clipForward(OtcLib.Standing memory, uint256, uint256, uint256 asked) internal
        returns (uint256) => otcExactOutClipFreeCVL(asked);
    function OtcLib._clipReverse(OtcLib.Standing memory, uint256, uint256 asked) internal
        returns (uint256) => otcExactOutClipFreeCVL(asked);
}

// A clip's answer: any fill up to the one it is asked to size, as in the round trip's free-clip setup.
function otcExactOutClipFreeCVL(uint256 asked) returns uint256 {
    uint256 filled;
    require(filled <= asked, "SAFE: a clip fills at most what it is asked");
    return filled;
}

// NOTE: The rule as written, the reverse fill's band clip answering any fill up to the one it sizes.
use rule hlMvAnExactOutReverseFillTakesNoMoreFiatThanItsHubCanPayFor;

// NOTE: The rule as written, the reverse fill's band clip answering any fill up to the one it sizes.
use rule hlMvAnExactOutReverseFillPaysAtMostWhatItsFiatBuys;

// NOTE: The rule as written, the forward fill's band clip answering any fill up to the one it sizes.
use rule hlMvAForwardFillSplitsItsFeeBetweenTheVaultAndTheGuarantors;
