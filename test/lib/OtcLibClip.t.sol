// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {SignedMath} from "@openzeppelin/contracts/utils/math/SignedMath.sol";
import {OtcLib} from "src/lib/OtcLib.sol";
import {ExitMath} from "src/math/ExitMath.sol";
import {OtcClipHarness} from "test/utils/OtcClipHarness.sol";

/// @notice The reverse fill's clip on a state the test builds from the exit maths alone: the top edge of the
/// effect band, the bottom edge, the search that finds the top-edge fill, and its bounds
/// @dev No fork. The test builds the library's own `Standing` from raw reserves, fixes the effect from the same
/// exit value the library reads, and recomputes the band's edges from the cap with its own copy of the formula
contract OtcLibClipTest is Test {
    uint256 internal constant WAD_TO_USDC = 1e12;
    uint256 internal constant BPS = 10_000;
    /// @dev The reverse clip measures its candidates at most this many times beyond the first, as in the library
    uint256 internal constant PASSES = 8;
    /// @dev The most times the sum's room under the cap is halved in a fuzzed state: from the whole cap to a
    /// sixteen millionth of it
    uint256 internal constant ROOM_HALVINGS = 24;
    /// @dev The most times the circulation is halved in a fuzzed state
    uint256 internal constant CIRC_HALVINGS = 16;
    /// @dev One USDC, 6 decimals
    uint256 internal constant ONE_USDC = 1e6;
    /// @dev The states the bound test walks, a fixed set of seeds
    uint256 internal constant BOUND_SEEDS = 4_000;
    /// @dev A nav() of a million dollars, USDC 6 dp, which puts the cap at 500 USDC
    uint256 internal constant ROOM_NAV = 1_000_000e6;

    /// @dev The state Cyfrin's reverse sale reached: a second currency with no desk effect, the first at the top of
    /// the sum's room, and the whole fiat balance of a seller offered at the block's price
    uint256 internal constant CY_CIRC = 10_139_111_733_518_324_273_256_908;
    uint256 internal constant CY_XR = 1_047_177_378_249_000_000_553_381;
    uint256 internal constant CY_YF = 106_959_535_703_004_775_238_844_483;
    uint256 internal constant CY_RATE = 1_333_013_410_114_905_755_951;
    uint256 internal constant CY_PRICE = 1_436_446_207_578_171_068_544;
    uint256 internal constant CY_NAV = 1_400_991_526_179;
    int256 internal constant CY_OTHERS = 700_132_922;
    uint256 internal constant CY_OFFER = 10_135_346_940_722_036_695_546_419;
    /// @dev The clip's fill on that state
    uint256 internal constant CY_CLIP = 4_089_454_270_756_662_744_185_985;

    /// @dev The exit curve's reserves, the circulation and the desk's net fiat of one fuzzed state
    struct Draw {
        uint256 rate;
        uint256 xR;
        uint256 yF;
        uint256 rho;
        uint256 circ;
        int256 netFiat;
    }

    OtcClipHarness internal harness;

    function setUp() public {
        harness = new OtcClipHarness();
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                       The test's state                     */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The gross dollars an exit of circ fiat redeems, rounded up to USDC precision, WAD
    function _exitValue(uint256 circ, uint256 xR, uint256 yF, uint256 rate) internal pure returns (uint256) {
        (bool ok, uint256 r) = ExitMath.tryOptimalR(circ, xR, yF, rate);
        require(ok, "the exit can be sized");
        return Math.ceilDiv(r, WAD_TO_USDC) * WAD_TO_USDC;
    }

    /// @dev A state with the desk's net fiat and net USDC given and the effect read off them. The band's edges are
    /// the library's formula from the cap, the effect and the other currencies' effects
    function _state(
        uint256 circ,
        uint256 xR,
        uint256 yF,
        uint256 rate,
        int256 netFiat,
        int256 usdcNet,
        uint256 navUsdc,
        int256 others
    ) internal returns (OtcLib.Standing memory s) {
        s.ok = true;
        s.navUsdc = navUsdc;
        s.others = others;
        s.usdcNet = usdcNet;
        s.circ = circ;
        s.xR = xR;
        s.yF = yF;
        s.pRate = rate;
        // forge-lint: disable-next-line(unsafe-typecast) , the test's circulation is far inside int256
        s.eBase = _exitValue(uint256(int256(circ) - netFiat), xR, yF, rate);
        (bool ok, int256 d) = harness.afterReverse(s, 1e18, 0);
        assertTrue(ok, "the state is defined");
        s.effect = d;
        _setBand(s);
    }

    /// @dev The edges the library sets for a fill: the cap on the effect and on the sum with the others
    function _setBand(OtcLib.Standing memory s) internal pure {
        // forge-lint: disable-next-line(unsafe-typecast) , the test's nav is far inside int256
        int256 cap = int256(Math.mulDiv(s.navUsdc, OtcLib.NAV_CAP_BPS, BPS));
        int256 sum = s.effect + s.others;
        s.hi = SignedMath.min(SignedMath.max(cap, s.effect), SignedMath.max(cap, sum) - s.others);
        s.lo = SignedMath.max(SignedMath.min(-cap, s.effect), SignedMath.min(-cap, sum) - s.others);
    }

    function _cyfrin() internal returns (OtcLib.Standing memory s) {
        s = _state(CY_CIRC, CY_XR, CY_YF, CY_RATE, 0, 0, CY_NAV, CY_OTHERS);
    }

    function _measure(OtcLib.Standing memory s, uint256 p, uint256 fill) internal view returns (int256 d) {
        bool ok;
        (ok, d) = harness.afterReverse(s, p, fill);
        require(ok, "the fill can be measured");
    }

    /// @dev The largest fill at or below `top` the effect of which is at or below the band's top, by bisection on
    /// the exit maths. It assumes the effect rises through the top once, as it does in the states built here
    function _bisectTop(OtcLib.Standing memory s, uint256 p, uint256 top) internal view returns (uint256 best) {
        uint256 up = top;
        while (up - best > 1) {
            uint256 mid = (best + up) / 2;
            (bool ok, int256 d) = harness.afterReverse(s, p, mid);
            if (ok && d <= s.hi) best = mid;
            else up = mid;
        }
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                  Cyfrin's state, the top edge               */
    /*.•°:°.´+˚.*°.˚:*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The whole offer would leave the effect above the band's top; the clip returns a fill whose measured
    /// effect is at or below it, and within a part in ten thousand of the largest such fill
    function test_clipReverse_cyfrinStateStopsAtTheTop() public {
        OtcLib.Standing memory s = _cyfrin();
        assertEq(s.effect, 0, "the second currency has no desk effect");
        assertEq(s.hi, 362_841, "the sum's room above the first currency is the second's room");
        assertGt(_measure(s, CY_PRICE, CY_OFFER), s.hi, "not vacuous: the whole offer crosses the top");

        uint256 filled = harness.clipReverse(s, CY_PRICE, CY_OFFER);
        int256 d = _measure(s, CY_PRICE, filled);
        assertGt(filled, 0, "the desk fills a part");
        assertLt(filled, CY_OFFER, "and not the whole offer");
        assertEq(d, s.hi, "the effect after the fill is on the top");
        assertGe(d, s.lo, "and above the bottom");

        // the effect moves by a unit or so between neighbouring fills, so the bisection and the clip may differ by
        // the few fills that sit on the edge itself
        uint256 largest = _bisectTop(s, CY_PRICE, CY_OFFER);
        assertGe(filled + largest / BPS, largest, "the clip stops within a part in ten thousand under the largest fill");
        assertLe(filled, largest + largest / BPS, "and not past it by more");
        emit log_named_uint("clip, fill", filled);
        emit log_named_uint("bisection, largest in-band fill", largest);
        emit log_named_int("effect after the clip", d);
    }

    /// @dev The pin: the clip's fill on this state to the wei, so a change to the search or its rounding is seen
    function test_clipReverse_cyfrinStateIsPinned() public {
        OtcLib.Standing memory s = _cyfrin();
        assertEq(harness.clipReverse(s, CY_PRICE, CY_OFFER), CY_CLIP, "the clip's fill");
    }

    /// @dev Where the effect rises from the start, as here, a fill of a hundredth of the offer is in band whole
    function test_clipReverse_aSmallFillInBandIsWhole() public {
        OtcLib.Standing memory s = _cyfrin();
        uint256 fill = CY_OFFER / 100;
        int256 d = _measure(s, CY_PRICE, fill);
        assertLe(d, s.hi, "not vacuous: the small fill is under the top");
        assertGe(d, s.lo, "and over the bottom");
        assertEq(harness.clipReverse(s, CY_PRICE, fill), fill, "it is returned whole");
    }

    function test_clipReverse_zeroOfferIsZero() public {
        assertEq(harness.clipReverse(_cyfrin(), CY_PRICE, 0), 0, "nothing to fill");
    }

    /// @dev An offer above the circulation cannot be measured, and the clip gives it no fill
    function test_clipReverse_anOfferAboveTheCirculationIsZero() public {
        assertEq(harness.clipReverse(_cyfrin(), CY_PRICE, CY_CIRC + 1), 0, "not measurable, not filled");
    }

    /// @dev A fill that lands exactly on the top is in band and is returned whole; one unit of room less and the
    /// clip cuts it
    function test_clipReverse_aFillExactlyOnTheTopIsWhole() public {
        OtcLib.Standing memory s = _cyfrin();
        s.hi = _measure(s, CY_PRICE, CY_OFFER);
        assertGe(s.hi, s.effect, "the top is above the start");
        assertEq(harness.clipReverse(s, CY_PRICE, CY_OFFER), CY_OFFER, "the whole offer lands on the top and fills");

        s.hi -= 1;
        uint256 filled = harness.clipReverse(s, CY_PRICE, CY_OFFER);
        assertLt(filled, CY_OFFER, "one unit under, the offer is cut");
        assertGt(filled, 0, "to a fill");
        assertLe(_measure(s, CY_PRICE, filled), s.hi, "that is at or under the top");
    }

    /// @dev The top edge is the band's, not a fixed number: with the sum's room used up elsewhere the same offer
    /// is cut harder, and with more room it is cut less
    function test_clipReverse_theTopMovesWithTheRoom() public {
        OtcLib.Standing memory s = _cyfrin();
        uint256 base = harness.clipReverse(s, CY_PRICE, CY_OFFER);
        s.hi += 100_000;
        uint256 wider = harness.clipReverse(s, CY_PRICE, CY_OFFER);
        s.hi -= 200_000 - 1;
        uint256 narrower = harness.clipReverse(s, CY_PRICE, CY_OFFER);
        assertGt(wider, base, "more room, a larger fill");
        assertLt(narrower, base, "less room, a smaller fill");
        assertLe(_measure(s, CY_PRICE, narrower), s.hi, "and the smaller fill is under the narrower top");
    }

    /// @dev With the effect already at the top and rising from the first unit filled, no fill worth a dollar is in
    /// band, so the clip gives the offer none
    function test_clipReverse_noRoomWhereTheEffectOnlyRisesFillsNothing() public {
        OtcLib.Standing memory s = _cyfrin();
        s.hi = s.effect;
        uint256 price = CY_PRICE * 2;
        assertGt(_measure(s, price, CY_OFFER), s.hi, "not vacuous: the offer ends above the top");
        uint256 largest = _bisectTop(s, price, CY_OFFER);
        assertLt(_gross(largest, price), ONE_USDC, "not vacuous: the largest in-band fill is under a dollar");
        assertEq(harness.clipReverse(s, price, CY_OFFER), 0, "no room, no fill");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*              The effect falls first, then crosses            */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The USDC a fill of fiat pays out at price p, 6 decimals
    function _gross(uint256 fill, uint256 p) internal pure returns (uint256) {
        return Math.mulDiv(fill, 1e18, p) / WAD_TO_USDC;
    }

    /// @dev The fill is in band, the effect first falls before the offer takes it past the top, and the clip's fill
    /// is measured inside the band and within a part in a hundred of the largest fill that is
    function _assertDipFill(OtcLib.Standing memory s, uint256 p, uint256 offer) internal {
        assertGt(_measure(s, p, offer), s.hi, "not vacuous: the whole offer ends above the top");
        uint256 largest = _bisectTop(s, p, offer);
        assertLt(_measure(s, p, largest / 2), s.effect, "not vacuous: the effect first falls");
        assertGt(_gross(largest, p), ONE_USDC, "not vacuous: an in-band fill worth a dollar exists");

        uint256 filled = harness.clipReverse(s, p, offer);
        assertGt(filled, 0, "the desk fills a part");
        int256 d = _measure(s, p, filled);
        assertGe(d, s.lo, "the effect is at or above the bottom");
        assertLe(d, s.hi, "and at or below the top");
        // the effect wobbles by a unit between neighbouring fills, so the bisection and the clip may differ by the
        // fills that sit on the edge itself
        assertLe(filled, largest + largest / 100, "not past the largest in-band fill by more than a part in a hundred");
        assertGe(filled + largest / 100, largest, "and within a part in a hundred under it");
    }

    /// @dev The effect sits on the top and falls first: the fills up to where it climbs back are in band
    function test_clipReverse_noRoomWhereTheEffectDipsFillsAPart() public {
        (OtcLib.Standing memory s, uint256 p, uint256 offer) = _dipOnTheTop();
        assertEq(s.hi, s.effect, "no room above the effect");
        _assertDipFill(s, p, offer);
    }

    /// @dev The same at another curve and price, with the effect above zero
    function test_clipReverse_noRoomOnAnotherCurveWhereTheEffectDipsFillsAPart() public {
        (OtcLib.Standing memory s, uint256 p, uint256 offer) = _dipOnAnotherCurve();
        assertEq(s.hi, s.effect, "no room above the effect");
        _assertDipFill(s, p, offer);
    }

    /// @dev The same with the band collapsed onto the effect: the top and the bottom are one value
    function test_clipReverse_aBandOfOneValueWhereTheEffectDipsFillsAPart() public {
        (OtcLib.Standing memory s, uint256 p, uint256 offer) = _dipOnABandOfOneValue();
        assertEq(s.hi, s.lo, "the band is one value");
        _assertDipFill(s, p, offer);
    }

    /// @dev No room above the effect and a bottom three units under it
    function test_clipReverse_noRoomAndAShallowBottomWhereTheEffectDipsFillsAPart() public {
        (OtcLib.Standing memory s, uint256 p, uint256 offer) = _dipShallowBottom();
        assertEq(s.hi, s.effect, "no room above the effect");
        _assertDipFill(s, p, offer);
    }

    /// @dev The effect dips far under the bottom before it climbs to the top, so the fills that measure under the
    /// bottom are not in band even though they are under the top: the returned fill is measured at or above it
    function test_clipReverse_aFillUnderTheBottomOfADipIsNotReturned() public {
        (OtcLib.Standing memory s, uint256 p, uint256 offer) = _dipUnderTheBottom();
        assertGt(_measure(s, p, offer), s.hi, "not vacuous: the whole offer ends above the top");
        assertLt(s.lo, s.effect, "the bottom is under the effect");
        uint256 largest = _bisectTop(s, p, offer);
        assertLt(_measure(s, p, largest / 2), s.lo, "not vacuous: the effect dips under the bottom");

        uint256 filled = harness.clipReverse(s, p, offer);
        assertGt(filled, 0, "the desk fills a part");
        int256 d = _measure(s, p, filled);
        assertGe(d, s.lo, "the effect is at or above the bottom");
        assertLe(d, s.hi, "and at or below the top");
    }

    /// @dev A band four units wide after a dip of millions of units, reached by a search of eight measurements, may
    /// find no fill in it; whatever the clip returns is in band
    function test_clipReverse_aBandFourUnitsWideAfterADeepDipIsInBandOrEmpty() public {
        (OtcLib.Standing memory s, uint256 p, uint256 offer) = _dipOnAThinBand();
        assertEq(s.hi - s.lo, 4, "the band is four units wide");
        assertGt(_measure(s, p, offer), s.hi, "not vacuous: the whole offer ends above the top");
        assertGt(_gross(_bisectTop(s, p, offer), p), ONE_USDC, "not vacuous: an in-band fill worth a dollar exists");

        uint256 filled = harness.clipReverse(s, p, offer);
        if (filled != 0) {
            int256 d = _measure(s, p, filled);
            assertGe(d, s.lo, "the effect is at or above the bottom");
            assertLe(d, s.hi, "and at or below the top");
        }
    }

    function _dipOnTheTop() internal pure returns (OtcLib.Standing memory s, uint256 p, uint256 offer) {
        s.ok = true;
        s.circ = 253_040_574_046_523_645_470_426_439;
        s.xR = 58_378_145_676_834_673_975_493_256;
        s.yF = 97_345_286_134_104_736_994_050_463_864;
        s.pRate = 1_776_198_705_215_328_047_957;
        s.eBase = 95_780_114_189_000_000_000_000;
        s.usdcNet = -23_748_167_736;
        s.effect = -1_402_668_415;
        s.hi = -1_402_668_415;
        s.lo = -37_524_216_059;
        s.navUsdc = 75_048_432_118_500;
        s.others = 72_764_736_472;
        p = 3_446_449_004_911_215_201_793;
        offer = 253_040_574_046_523_645_470_426_439;
    }

    function _dipOnAnotherCurve() internal pure returns (OtcLib.Standing memory s, uint256 p, uint256 offer) {
        s.ok = true;
        s.circ = 275_615_090_792_941_263_081_262_551;
        s.xR = 25_753_914_279_703_478_959_055_165;
        s.yF = 23_980_101_000_712_887_174_960_549_775;
        s.pRate = 2_790_304_217_079_307_381_484;
        s.eBase = 79_535_417_632_000_000_000_000;
        s.usdcNet = 26_613_410_113;
        s.effect = 32_140_560_360;
        s.hi = 32_140_560_360;
        s.lo = -17_181_305_095;
        s.navUsdc = 34_362_610_190_754;
        s.others = 50_969_824_358;
        p = 3_725_522_305_926_422_794_164;
        offer = 275_615_090_792_941_263_081_262_551;
    }

    function _dipOnABandOfOneValue() internal pure returns (OtcLib.Standing memory s, uint256 p, uint256 offer) {
        s.ok = true;
        s.circ = 807_227_130_741_765_875_019_001_543;
        s.xR = 57_745_253_305_981_658_517_841_260;
        s.yF = 34_582_361_872_960_191_419_833_620_885;
        s.pRate = 2_970_625_005_461_565_835_687;
        s.eBase = 301_718_094_579_000_000_000_000;
        s.usdcNet = -96_026_350_795;
        s.effect = -20_304_803_438;
        s.hi = -20_304_803_438;
        s.lo = -20_304_803_438;
        s.navUsdc = 23_680_554_730_765;
        s.others = 6_615_709_303;
        p = 3_572_001_658_667_211_340_415;
        offer = 807_227_130_741_765_875_019_001_543;
    }

    function _dipShallowBottom() internal pure returns (OtcLib.Standing memory s, uint256 p, uint256 offer) {
        s.ok = true;
        s.circ = 585_255_456_898_487_325_112_748_164;
        s.xR = 47_362_839_370_814_401_979_936_813;
        s.yF = 132_231_544_077_615_380_909_252_234_956;
        s.pRate = 3_941_112_087_032_989_827_790;
        s.eBase = 47_124_408_483_000_000_000_000;
        s.usdcNet = 55_225_314_377;
        s.effect = 15_492_409_402;
        s.hi = 15_492_409_402;
        s.lo = 15_492_409_399;
        s.navUsdc = 73_370_156_832_074;
        s.others = -77_157_480_540;
        p = 6_739_728_885_376_646_981_616;
        offer = 490_953_385_242_081_245_932_533_712;
    }

    function _dipUnderTheBottom() internal pure returns (OtcLib.Standing memory s, uint256 p, uint256 offer) {
        s.ok = true;
        s.circ = 2_726_141_529_253_170_613_376_011_720;
        s.xR = 70_483_778_023_542_800_469_398_774;
        s.yF = 10_396_389_233_278_389_869_063_742_584;
        s.pRate = 4_178_483_106_167_958_362_324;
        s.eBase = 401_650_190_303_000_000_000_000;
        s.usdcNet = 224_026_021_093;
        s.effect = -4_308_497_103;
        s.hi = -4_308_497_102;
        s.lo = -4_308_497_106;
        s.navUsdc = 35_693_335_160_710;
        s.others = -2_532_107_996;
        p = 4_328_579_149_951_576_704_888;
        offer = 618_826_165_860_273_923_787_040_403;
    }

    function _dipOnAThinBand() internal pure returns (OtcLib.Standing memory s, uint256 p, uint256 offer) {
        s.ok = true;
        s.circ = 331_297_805_709_738_670_721_335_414;
        s.xR = 59_841_273_183_698_633_432_051_505;
        s.yF = 34_548_940_893_361_898_332_674_457_784;
        s.pRate = 2_500_402_823_123_151_513_093;
        s.eBase = 119_235_507_176_000_000_000_000;
        s.usdcNet = -13_703_314_108;
        s.effect = -2_074_447_404;
        s.hi = -2_074_447_401;
        s.lo = -2_074_447_405;
        s.navUsdc = 17_591_423_009_072;
        s.others = 19_907_044_429;
        p = 3_079_284_707_899_778_341_063;
        offer = 182_896_989_415_027_250_132_534_042;
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    The bottom edge, unchanged               */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev A price low enough that the fill pays out more than the exit value it removes takes the effect down;
    /// the clip lands it at or above the bottom, as before
    function test_clipReverse_theBottomEdgeStillClips() public {
        OtcLib.Standing memory s = _cyfrin();
        uint256 price = CY_RATE; // the fiat is bought at the protocol rate: well above the exit value per dollar
        int256 whole = _measure(s, price, CY_OFFER);
        // a bottom narrower than the whole offer's effect, so the clip has to cut
        s.lo = whole / 2;
        s.hi = type(int128).max;
        uint256 filled = harness.clipReverse(s, price, CY_OFFER);
        int256 d = _measure(s, price, filled);
        assertGt(filled, 0, "the desk fills a part");
        assertLt(filled, CY_OFFER, "and not the whole offer");
        assertGe(d, s.lo, "the effect is at or above the bottom");
    }

    /// @dev A fill that lands exactly on the bottom is whole; one unit of room less and it is cut
    function test_clipReverse_aFillOneUnderTheBottomIsCut() public {
        OtcLib.Standing memory s = _cyfrin();
        int256 whole = _measure(s, CY_RATE, CY_OFFER);
        s.hi = type(int128).max;
        s.lo = whole;
        assertEq(harness.clipReverse(s, CY_RATE, CY_OFFER), CY_OFFER, "a fill on the bottom is whole");
        s.lo = whole + 1;
        uint256 filled = harness.clipReverse(s, CY_RATE, CY_OFFER);
        assertLt(filled, CY_OFFER, "one unit under the bottom, the offer is cut");
        assertGe(_measure(s, CY_RATE, filled), s.lo, "to a fill at or above it");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*             The bottom edge, small circulation             */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev A holder sells while the block's price leads the live street price, and the other currencies have left
    /// this one `room` raw USDC units above the bottom of the sum's room. The desk has no fill of its own yet
    function _roomAboveTheBottom(uint256 circ, uint256 xR, uint256 yF, uint256 rate, int256 room)
        internal
        returns (OtcLib.Standing memory s)
    {
        int256 cap = _capOf(ROOM_NAV);
        s = _state(circ, xR, yF, rate, 0, 0, ROOM_NAV, room - cap);
        assertEq(s.effect, 0, "no desk fill yet");
        assertEq(s.lo, -room, "the bottom is the room the others left");
    }

    function _capOf(uint256 navUsdc) internal pure returns (int256) {
        // forge-lint: disable-next-line(unsafe-typecast) , the test's nav is far inside int256
        return int256(Math.mulDiv(navUsdc, OtcLib.NAV_CAP_BPS, BPS));
    }

    /// @dev The largest fill under the first point where the effect leaves the band's bottom. `top` is past it
    function _bisectBottom(OtcLib.Standing memory s, uint256 p, uint256 top) internal view returns (uint256 best) {
        uint256 up = top;
        while (up - best > 1) {
            uint256 mid = (best + up) / 2;
            if (_measure(s, p, mid) >= s.lo) best = mid;
            else up = mid;
        }
    }

    /// @dev The circulation is small enough that selling all of it would end back inside the band, so the fills
    /// that fall below the bottom are a span in the middle. About 1,490 dollars of fiat out and 1.03 USDC of room:
    /// the fill where the effect first reaches the bottom is the one the clip returns
    function test_clipReverse_aSaleThatDipsAndRecoversStopsAtTheFirstCrossing() public {
        uint256 rate = 1_400e18;
        uint256 xR = 50_000e18;
        uint256 yF = xR * 66;
        uint256 p = 1_467.1728e18; // 8 bps over the live street price of 1,466
        uint256 circ = 2_184_340e18;
        uint256 offer = 1_508_186.916327129514682081e18;
        OtcLib.Standing memory s = _roomAboveTheBottom(circ, xR, yF, rate, 1_033_373);
        assertGe(_measure(s, p, circ), s.lo, "not vacuous: selling everything ends inside the band");
        assertLt(_measure(s, p, offer), s.lo, "not vacuous: the offer ends below the bottom");

        uint256 filled = harness.clipReverse(s, p, offer);
        uint256 first = _bisectBottom(s, p, offer);
        assertGt(filled, 0, "the desk fills a part");
        assertGe(_measure(s, p, filled), s.lo, "the effect is at or above the bottom");
        assertApproxEqAbs(filled, first, first / BPS, "and the fill is the one at the first crossing");
    }

    /// @dev A currency at 3.6725 fiat per dollar with a premium of a quarter: its live street price is 3.9225. The
    /// other currencies have left `room` raw USDC units above the bottom
    function _weakPremium(uint256 circ, int256 room) internal returns (OtcLib.Standing memory s) {
        uint256 xR = 50_000e18;
        s = _roomAboveTheBottom(circ, xR, xR / 4, 3.6725e18, room);
    }

    /// @dev Where the root's product form has no usable denominator the clip gives no fill, and does not revert.
    /// 84 dollars of fiat out, 0.000034 USDC of room, and a block price 1 bp over the live one
    function test_clipReverse_aRootWithNoUsableDenominatorFillsNothing() public {
        OtcLib.Standing memory s = _weakPremium(308.606095368784500003e18, 34);
        uint256 p = 3.92289225e18;
        uint256 offer = 294.988202775641801959e18;
        assertLt(_measure(s, p, offer), s.lo, "not vacuous: the offer ends below the bottom");
        assertEq(harness.clipReverse(s, p, offer), 0, "no fill");
    }

    /// @dev Where the root lands past the exit value the edge puts at a zero fill there is no fill to size, and the
    /// clip gives none. 1,460 dollars of fiat out, 1.07 USDC of room, and a block price 10 bps over the live one
    function test_clipReverse_aRootPastTheStartFillsNothing() public {
        OtcLib.Standing memory s = _weakPremium(5_361.638387245140000007e18, 1_074_196);
        uint256 p = 3.9264225e18;
        uint256 offer = 2_360.926219693369226944e18;
        assertLt(_measure(s, p, offer), s.lo, "not vacuous: the offer ends below the bottom");
        assertEq(harness.clipReverse(s, p, offer), 0, "no fill");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                  The top edge, a dust sale                 */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The smallest circulation whose exit value is one raw USDC unit over that of 1,000 fiat, and the state
    /// with `above` wei more than that in circulation and no room above the effect: another currency has used the
    /// whole sum's room. A holder sets such a circulation with an exact-out buy
    function _atAnExitValueStep(uint256 above) internal returns (OtcLib.Standing memory s, uint256 p) {
        uint256 rate = 1_400e18;
        uint256 xR = 50_000e18;
        uint256 yF = xR * 66;
        uint256 lo = 1_000e18;
        uint256 unit = _exitValue(lo, xR, yF, rate);
        uint256 hi = lo + 2 * rate;
        assertGt(_exitValue(hi, xR, yF, rate), unit, "not vacuous: a step lies in the range");
        while (hi - lo > 1) {
            uint256 mid = (lo + hi) / 2;
            if (_exitValue(mid, xR, yF, rate) > unit) hi = mid;
            else lo = mid;
        }
        s = _state(hi + above, xR, yF, rate, 0, 0, ROOM_NAV, _capOf(ROOM_NAV));
        assertEq(s.hi, s.effect, "no room above the effect");
        p = rate + 66e18;
    }

    /// @dev A sale of 200 wei from 100 wei above the step crosses it and would put the effect one unit over the
    /// top; the desk keeps the 100 wei that do not cross
    function test_clipReverse_aDustSaleAcrossOneUnitOfExitValueKeepsThePartThatDoesNotCross() public {
        (OtcLib.Standing memory s, uint256 p) = _atAnExitValueStep(100);
        assertEq(_measure(s, p, 200), s.hi + 1, "not vacuous: the whole sale ends one unit over the top");

        uint256 filled = harness.clipReverse(s, p, 200);
        assertEq(filled, 100, "the largest fill that does not cross the step");
        assertEq(_measure(s, p, filled), s.hi, "it leaves the effect on the top");
        assertEq(_measure(s, p, filled + 1), s.hi + 1, "and one wei more would cross");
    }

    /// @dev The same at any distance from the step and any sale of up to 200 wei across it
    function test_fuzz_clipReverse_aDustSaleAcrossOneUnitOfExitValue(uint256 above, uint256 offer) public {
        above = bound(above, 1, 199);
        offer = bound(offer, above + 1, 200);
        (OtcLib.Standing memory s, uint256 p) = _atAnExitValueStep(above);
        assertEq(harness.clipReverse(s, p, offer), above, "the part that does not cross the step");
    }

    /// @dev Around the sale that dips and recovers: any small circulation, any price lead of the block over the
    /// live street price up to the door's 10 bps, and any room up to a few dollars
    function test_fuzz_clipReverse_aSmallCirculationAboveTheBottom(
        uint256 circ,
        uint256 leadBps,
        int256 room,
        uint256 offer
    ) public {
        uint256 street = 1_466e18;
        circ = bound(circ, 1e12, 5_000_000e18);
        leadBps = bound(leadBps, 0, 10);
        room = bound(room, 0, 5_000_000);
        offer = bound(offer, 1, circ);
        OtcLib.Standing memory s = _roomAboveTheBottom(circ, 50_000e18, 3_300_000e18, 1_400e18, room);
        uint256 p = street * (BPS + leadBps) / BPS;

        uint256 filled = harness.clipReverse(s, p, offer);
        assertLe(filled, offer, "never more than offered");
        if (filled != 0) {
            assertGe(_measure(s, p, filled), s.lo, "the effect is at or above the bottom");
            assertLe(_measure(s, p, filled), s.hi, "and at or below the top");
        }
    }

    /// @dev Around the two states with no fill: under 8,000 dollars of fiat out and at most 2 USDC of room. The
    /// clip never reverts, and a fill it returns is in band
    function test_fuzz_clipReverse_aHairOfRoomAboveTheBottom(uint256 circ, uint256 leadBps, int256 room, uint256 offer)
        public
    {
        circ = bound(circ, 1e18, 30_000e18);
        leadBps = bound(leadBps, 0, 10);
        room = bound(room, 0, 2_000_000);
        offer = bound(offer, 1, circ);
        OtcLib.Standing memory s = _weakPremium(circ, room);
        uint256 p = 3.9225e18 * (BPS + leadBps) / BPS;

        uint256 filled = harness.clipReverse(s, p, offer);
        assertLe(filled, offer, "never more than offered");
        if (filled != 0) {
            assertGe(_measure(s, p, filled), s.lo, "the effect is at or above the bottom");
            assertLe(_measure(s, p, filled), s.hi, "and at or below the top");
        }
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    The search, fuzzed                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev One fuzzed state: the exit curve's reserves, the circulation, the price's lead over the street, the
    /// desk's standing net sale and effect, and the nav the cap is taken of
    function _build(uint256 a, uint256 b, uint256 c, uint256 d)
        internal
        returns (OtcLib.Standing memory s, uint256 p, uint256 offer)
    {
        Draw memory k = _draw(a, b);
        // the price a reverse fill clears at is the street price or up to twelve bps above it
        p = Math.mulDiv(k.rate + k.rho, BPS + bound(c, 0, 12), BPS);
        offer = c % 4 == 0 ? k.circ : bound(uint256(keccak256(abi.encode(c, 3))), 1, k.circ);
        s = _place(k, d);
    }

    function _draw(uint256 a, uint256 b) internal pure returns (Draw memory k) {
        k.rate = bound(uint256(keccak256(abi.encode(a, 1))), 1e18, 5e21);
        k.xR = bound(uint256(keccak256(abi.encode(a, 2))), 1e20, 1e25);
        // the vpAMM's price is between a hundredth and the whole of the protocol rate
        k.rho = Math.mulDiv(k.rate, bound(a, 100, 10_000), BPS);
        k.yF = Math.mulDiv(k.xR, k.rho, 1e18);
        // the circulation is up to twice the fiat reserve and is halved by a draw, so the exit's price impact runs
        // from the price's own skew down to nothing
        k.circ = (bound(b, k.yF / 100_000, k.yF * 2) >> (b % CIRC_HALVINGS)) + 1e18;
        // forge-lint: disable-next-line(unsafe-typecast) , the circulation is far inside int256
        int256 quarter = int256(k.circ / 4);
        // forge-lint: disable-next-line(unsafe-typecast) , the value is hashed to any 256 bits and bounded after
        k.netFiat = bound(int256(uint256(keccak256(abi.encode(b, 5)))), -quarter, quarter);
    }

    /// @dev Puts the desk's stored USDC where the effect starts inside the band, and the other currencies' effects
    /// inside it too, for a nav drawn from d
    function _place(Draw memory k, uint256 d) internal returns (OtcLib.Standing memory) {
        uint256 navUsdc = bound(uint256(keccak256(abi.encode(d, 4))), 1e9, 1e14);
        // forge-lint: disable-next-line(unsafe-typecast) , the test's nav is far inside int256
        int256 cap = int256(Math.mulDiv(navUsdc, OtcLib.NAV_CAP_BPS, BPS));
        // forge-lint: disable-next-line(unsafe-typecast) , the value is hashed to any 256 bits and bounded after
        int256 start = bound(int256(uint256(keccak256(abi.encode(d, 7)))), -cap, cap);
        // two thirds of the states leave the sum a room under the cap that halves with the draw, so the top
        // edge is near; the rest put the other currencies' effects anywhere in the band
        // forge-lint: disable-next-line(unsafe-typecast) , the value is hashed to any 256 bits and bounded after
        int256 others = bound(int256(uint256(keccak256(abi.encode(d, 6)))), -cap, cap);
        if (d % 3 != 0) others = cap - (cap >> (d % ROOM_HALVINGS)) - start;
        // forge-lint: disable-next-line(unsafe-typecast) , the circulation is far inside int256
        uint256 eBase = _exitValue(uint256(int256(k.circ) - k.netFiat), k.xR, k.yF, k.rate);
        uint256 eNow = _exitValue(k.circ, k.xR, k.yF, k.rate);
        // the stored USDC that puts the effect at start
        // forge-lint: disable-next-line(unsafe-typecast) , the exit values are far inside int256
        int256 usdcNet = start + (int256(eNow) - int256(eBase)) / int256(WAD_TO_USDC);
        return _state(k.circ, k.xR, k.yF, k.rate, k.netFiat, usdcNet, navUsdc, others);
    }

    /// @dev Over any state and any offer: the clip never fills more than offered; fills the whole offer when
    /// its effect is in the band; and otherwise returns nothing or a fill whose own measured effect is at or above
    /// the bottom and at or below the top
    function test_fuzz_clipReverse_anyFillStartingInBandEndsInBand(uint256 a, uint256 b, uint256 c, uint256 d) public {
        (OtcLib.Standing memory s, uint256 p, uint256 offer) = _build(a, b, c, d);
        (bool okWhole, int256 dWhole) = harness.afterReverse(s, p, offer);
        uint256 filled = harness.clipReverse(s, p, offer);
        assertLe(filled, offer, "never more than offered");
        if (!okWhole) {
            assertEq(filled, 0, "an offer that cannot be measured is not filled");
        } else if (dWhole >= s.lo && dWhole <= s.hi) {
            assertEq(filled, offer, "an offer whose effect is in the band is filled whole");
        } else {
            assertLt(filled, offer, "an offer whose effect is out of the band is cut");
            if (filled != 0) {
                (bool ok, int256 dFill) = harness.afterReverse(s, p, filled);
                assertTrue(ok, "a returned fill can be measured");
                assertGe(dFill, s.lo, "its effect is at or above the bottom");
                assertLe(dFill, s.hi, "and at or below the top");
            }
        }
    }

    /// @dev The fuzz builder reaches both edges: over a fixed set of seeds some offers end above the top and some
    /// below the bottom, and the top clip returns a fill for most of the first
    function test_builder_reachesBothEdgesAndTheTopSearch() public {
        uint256 above;
        uint256 below;
        uint256 searched;
        for (uint256 i = 0; i < 400; i++) {
            (OtcLib.Standing memory s, uint256 p, uint256 offer) = _build(
                uint256(keccak256(abi.encode(i, 11))),
                uint256(keccak256(abi.encode(i, 12))),
                uint256(keccak256(abi.encode(i, 13))),
                uint256(keccak256(abi.encode(i, 14)))
            );
            (bool ok, int256 dWhole) = harness.afterReverse(s, p, offer);
            if (!ok) continue;
            if (dWhole > s.hi) {
                above++;
                if (harness.clipReverse(s, p, offer) != 0) searched++;
            } else if (dWhole < s.lo) {
                below++;
            }
        }
        emit log_named_uint("seeds ending above the top", above);
        emit log_named_uint("seeds ending below the bottom", below);
        emit log_named_uint("top clips that returned a fill", searched);
        assertGe(above, 10, "the builder reaches the top edge");
        assertGe(below, 10, "and the bottom edge");
        assertGe(searched, above / 2, "and the search returns a fill for most states above the top");
    }

    /// @dev The search measures a bounded number of fills. One measured call costs `unit` gas; the whole clip, the
    /// first measure and at most PASSES more, costs under (PASSES + 2) of them, in the worst of many states above the
    /// top. Some of the states need more than PASSES measurements to converge, so a search without the bound exceeds it
    function test_clipReverse_theSearchIsBoundedByItsPasses() public {
        uint256 worstClip;
        uint256 unit;
        for (uint256 i = 0; i < BOUND_SEEDS; i++) {
            (OtcLib.Standing memory s, uint256 p, uint256 offer) = _build(
                uint256(keccak256(abi.encode(i, 31))),
                uint256(keccak256(abi.encode(i, 32))),
                uint256(keccak256(abi.encode(i, 33))),
                uint256(keccak256(abi.encode(i, 34)))
            );
            (bool ok, int256 dWhole) = harness.afterReverse(s, p, offer);
            if (!ok || dWhole <= s.hi) continue;
            uint256 g = gasleft();
            harness.afterReverse(s, p, offer);
            uint256 one = g - gasleft();
            g = gasleft();
            harness.clipReverse(s, p, offer);
            uint256 clip = g - gasleft();
            if (clip > worstClip) {
                worstClip = clip;
                unit = one;
            }
            assertLe(clip, (PASSES + 2) * one, "the clip costs at most the first measure and PASSES more");
        }
        assertGt(unit, 0, "not vacuous: some state ended above the top");
        emit log_named_uint("worst clip gas", worstClip);
        emit log_named_uint("one measure gas", unit);
    }
}
