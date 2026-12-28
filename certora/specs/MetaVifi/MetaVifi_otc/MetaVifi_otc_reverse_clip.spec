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

// --- high_level ---

// MV-HL-290: a reverse fill past the band's top is cut to one inside it, or none.
// NOTE: The cut fill is measured again with the booking maths the clip uses; a fill cut to zero fills nothing.
rule hlMvAReverseFillPastTheBandsTopIsCutIntoTheBand(OtcLib.Standing s, uint256 p, uint256 filled0) {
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

// The circulating fiat tokens at MV-RC-230's start: the stable pool's seed and the 19,788,305.64 the last buyer got.
definition MV_DESK_CUT_CIRCULATING() returns mathint = 33742805641425082219672165;

// ExitMath's root at that start once a sale of `sold` fiat tokens left circulation.
function mvDeskCutRoot(uint256 sold, uint256 root) {
    require(ghostReverseClipExitRoot(assert_uint256(MV_DESK_CUT_CIRCULATING() - sold), 2064793814615384616261071,
        135246494358574917839234100, 1328588976091540529943) == root,
        "UNSAFE: the exit's size at this start's nine amounts is ExitMath's own integer, worked out by hand");
}

// The sale asked and the eight smaller ones the clip's search measures, in its order.
function mvDeskCutRoots() {
    mvDeskCutRoot(19000000000000000000000000, 10572659869772473894794);
    mvDeskCutRoot(9500000000000000000000000, 17382762674049509806897);
    mvDeskCutRoot(4750000000000000000000000, 20787004366979236141148);
    mvDeskCutRoot(8620449414615642412836839, 18013162009919331844689);
    mvDeskCutRoot(8618491145274480561992809, 18014565537485047538278);
    mvDeskCutRoot(8619703407247580755372446, 18013696687098067159687);
    mvDeskCutRoot(8619373671990897502773184, 18013933014406815041231);
    mvDeskCutRoot(8619538539619239129072815, 18013814850752767016371);
    mvDeskCutRoot(8619456105805068315922999, 18013873932579872507785);
}

// The standing OtcLib._standing works out for NGN after these steps:
// - its registration, after a vault deposit of 1,000,000 USDC, and a second deposit of 1,400,000 USDC;
// - at a rate of 1,210, two desk sales, for 9,800 and for 3,700 USDC, each bought back whole at the street price;
// - at a rate of 1,329, 2,000,000 USDC of depth added from the hub, with 15,000 USDC left in it;
// - a vault payout of 230,000 USDC, which lowers the band's cap under the desk's effect, so the effect is the top;
// - at a rate of 1,300, a purchase of 14,500 USDC in the block of the sale, which lowers the live price.
// Each new rate has its hour of delay and one more poke of the gate, the depth comes before the payout's epoch falls
// due or after it is priced, and nobody calls convertExcessHeadroom between the steps.
function setupMvDeskCutStanding(OtcLib.Standing s) {
    require(s.ok && s.navUsdc == 2165446913677 && to_mathint(s.effect) == 1085842358 && to_mathint(s.others) == 0
        && to_mathint(s.usdcNet) == 1085842358,
        "SCOPE: the NAV, the desk's effect and its net dollars after those steps, one currency");
    require(to_mathint(s.circ) == MV_DESK_CUT_CIRCULATING() && s.xR == 2064793814615384616261071
        && s.yF == 135246494358574917839234100 && s.pRate == 1328588976091540529943
        && s.eBase == 24190702997000000000000,
        "SCOPE: the circulating fiat, the vpAMM's curve, the protocol rate and the exit value after those steps");
    require(to_mathint(s.hi) == 1085842358 && to_mathint(s.lo) == -1082723456,
        "SCOPE: the band the code gives there, its top at the effect and its bottom at 5 bps of the NAV");
    mvDeskCutRoots();
}

// MV-RC-230: a reverse fill past the band's top can be cut to a fill above zero.
// NOTE: The sale of 19,000,000 fiat tokens would pass the top by 2.36 USDC, and 8,619,373.67 of them fill.
// UNSAFE: one standing by hand, no run plays its steps: each rate served, no excess headroom moved; we lose others
rule rcMvAReverseFillPastTheBandsTopCanBeCutAboveZero(OtcLib.Standing s, uint256 p, uint256 filled0) {
    setupMvDeskCutStanding(s);
    require(p == 1395449999999999999999 && filled0 == 19000000000000000000000000,
        "SCOPE: a sale of 19,000,000 fiat tokens at the block's first street price, the higher of it and the live one");

    bool okWhole;
    int256 dWhole;
    okWhole, dWhole = afterReverse(s, p, filled0);

    uint256 filled = clipReverse(s, p, filled0);

    satisfy(filled0 != 0 && okWhole && dWhole > s.hi && filled != 0,
        "a reverse fill past the band's top is cut to a fill above zero");
}
