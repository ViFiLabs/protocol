// The setup of the round trip that holds whatever its fills' clips let through: the slice's, with both band clips
// answering any fill up to the one asked; its name sorts after the slice's definitions, which it imports.

import "MetaVifi_otc_slice_definitions.spec";

methods {
    // SAFE: both clips return at most the fill they are asked to size, so any such fill covers their answer
    function OtcLib._clipForward(OtcLib.Standing memory, uint256, uint256, uint256 asked) internal
        returns (uint256) => otcClipFreeCVL(asked);
    function OtcLib._clipReverse(OtcLib.Standing memory, uint256, uint256 asked) internal
        returns (uint256) => otcClipFreeCVL(asked);
}

// A clip's answer: any fill up to the one it is asked to size.
function otcClipFreeCVL(uint256 asked) returns uint256 {
    uint256 filled;
    require(filled <= asked, "SAFE: a clip fills at most what it is asked");
    return filled;
}
