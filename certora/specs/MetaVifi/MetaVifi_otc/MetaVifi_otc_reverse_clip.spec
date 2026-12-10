// A reverse fill that would leave the desk's effect above the band's top is cut back into the band. Own file: the
// reverse clip alone, on its own harness.

import "../../shared/math.spec";

methods {
    function clipReverse(OtcLib.Standing, uint256, uint256) external returns (uint256) envfree;
    function afterReverse(OtcLib.Standing, uint256, uint256) external returns (bool, int256) envfree;
    // UNSAFE: past its first two lines, the exit root is a fixed free function of its inputs; overflows answered
    function ExitMath.tryOptimalR(uint256 exitF, uint256 xR, uint256 yF, uint256 pR) internal returns (bool, uint256)
        => tryOptimalRReverseClipCVL(exitF, xR, yF, pR);
}

// The exit root for each input past a zero rate and a zero exit.
persistent ghost ghostReverseClipExitRoot(uint256, uint256, uint256, uint256) returns uint256;

// ExitMath.tryOptimalR: unsolved at a zero rate and zero for a zero exit, as its first two lines return; else the
// root, the same for the same input.
function tryOptimalRReverseClipCVL(uint256 exitF, uint256 xR, uint256 yF, uint256 pR) returns (bool, uint256) {
    if (pR == 0) {
        return (false, 0);
    }
    if (exitF == 0) {
        return (true, 0);
    }
    return (true, ghostReverseClipExitRoot(exitF, xR, yF, pR));
}

// --- unit_tests ---

// MV-UT-208: a reverse fill that would leave the desk's effect above the band's top is cut into the band.
// NOTE: The cut fill is measured again with the booking maths the clip uses; a fill cut to zero fills nothing.
rule utMvAReverseFillPastTheBandsTopIsCutIntoTheBand(OtcLib.Standing s, uint256 p, uint256 filled0) {
    bool okWhole;
    int256 dWhole;
    okWhole, dWhole = afterReverse(s, p, filled0);

    uint256 filled = clipReverse(s, p, filled0);

    bool ok;
    int256 d;
    ok, d = afterReverse(s, p, filled);
    assert(filled0 != 0 && okWhole && dWhole > s.hi
        => filled < filled0 && (filled == 0 || (ok && s.lo <= d && d <= s.hi)),
        "a reverse fill past the band's top is cut to a fill inside the band, or to none");
}

// --- reachability ---

// MV-RC-230: a reverse fill past the band's top can be cut to a fill above zero.
rule rcMvAReverseFillPastTheBandsTopCanBeCutAboveZero(OtcLib.Standing s, uint256 p, uint256 filled0) {
    bool okWhole;
    int256 dWhole;
    okWhole, dWhole = afterReverse(s, p, filled0);

    uint256 filled = clipReverse(s, p, filled0);

    satisfy(filled0 != 0 && okWhole && dWhole > s.hi && filled != 0,
        "a reverse fill past the band's top is cut to a fill above zero");
}
