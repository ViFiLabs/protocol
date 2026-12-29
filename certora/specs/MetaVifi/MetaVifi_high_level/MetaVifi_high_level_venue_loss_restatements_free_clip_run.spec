// Entry file for two exit headroom rules past the prover's size limit, the fill search free. Own file: that answer.

import "MetaVifi_high_level_venue_loss_restatements.spec";

methods {
    // SAFE: the clip returns at most the fill it is asked to size, so any such fill covers its answer
    function OtcLib._clipReverse(OtcLib.Standing memory, uint256, uint256 asked) internal
        returns (uint256) => highLevelVenueLossClipFreeCVL(asked);
}

// The clip's answer: any fill up to the one it is asked to size.
function highLevelVenueLossClipFreeCVL(uint256 asked) returns uint256 {
    uint256 filled;
    require(filled <= asked, "SAFE: a clip fills at most what it is asked");
    return filled;
}

// NOTE: Each rule as written; only the clip changes. A free clip covers every fill the real one returns, so an assert
// Verified here holds for the code.
use rule hlMvContractionLowersHeadroomByAtMostTheVenueLossPastTheFloat;
use rule hlMvContractionWithTheDeskOnLowersHeadroomByAtMostTheVenueLossPastTheFloat;
