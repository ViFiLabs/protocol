// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {ExitMath} from "src/math/ExitMath.sol";
import {Errors} from "src/utils/Errors.sol";

/// @notice Canon Definition 7's optimal-redemption root. Pure, so no fork and no RPC.
contract ExitMathTest is Test {
    uint256 internal constant WAD = 1e18;
    /// @dev One draw in this many is a dust reserve below one whole token, down to one wei
    uint256 internal constant DUST_ONE_IN = 4;

    // A pool and rate in the shape genesis produces: reserves an order apart, P_R near O_R.
    uint256 internal constant X_R = 50_000e18;
    uint256 internal constant Y_F = 66_650_000e18;
    uint256 internal constant P_R = 1_333e18;

    /// @dev Committing nothing buys nothing, and must do so without dividing by anything.
    function test_optimalR_isZeroForZeroExit() public pure {
        assertEq(ExitMath.optimalR(0, X_R, Y_F, P_R), 0, "no fiat committed, no R bought");
    }

    /// @dev Monotone: more committed fiat buys strictly more R. A root that saturated or
    /// wrapped would still pass a single-point check.
    function test_optimalR_isMonotoneInTheCommittedFiat() public pure {
        uint256 small = ExitMath.optimalR(1_000e18, X_R, Y_F, P_R);
        uint256 mid = ExitMath.optimalR(10_000e18, X_R, Y_F, P_R);
        uint256 large = ExitMath.optimalR(100_000e18, X_R, Y_F, P_R);
        assertGt(mid, small, "more fiat buys more R");
        assertGt(large, mid, "and still does at scale");
    }

    /// @dev THE POOL CANNOT BE EMPTIED. The plus branch of the quadratic exceeds `X_R`,
    /// which would divide by zero in the swap leg `Y_F*x/(X_R - x)`; canon calls the minus
    /// branch the physical root for exactly this reason. Asserted at an exit far larger than
    /// the whole fiat reserve, where a wrong branch would be obvious.
    function test_optimalR_neverReachesThePoolsReserve() public pure {
        assertLt(ExitMath.optimalR(Y_F * 10, X_R, Y_F, P_R), X_R, "the physical root stays inside the pool");
    }

    /// @dev The identity the root exists to satisfy: the committed fiat splits exactly into
    /// the swap leg and the exercise leg, with nothing refunded at the optimum. This is what
    /// distinguishes a WRONG root from an imprecise one -- a root off by a percent still
    /// passes monotonicity and the bound above, and fails here.
    function test_optimalR_splitsTheCommittedFiatExactly() public pure {
        uint256 exitF = 25_000e18;
        uint256 x = ExitMath.optimalR(exitF, X_R, Y_F, P_R);

        uint256 swapLeg = Math_mulDiv(Y_F, x, X_R - x);
        uint256 exerciseLeg = Math_mulDiv(x, P_R, WAD);
        assertApproxEqRel(swapLeg + exerciseLeg, exitF, 1e9, "swap leg + exercise leg == the fiat committed");
    }

    /// @dev A currency with no fiat against its reserve has no exercise price, so the
    /// quadratic degenerates to a line and there is no exit to quote. Named rather than a
    /// division panic.
    function test_optimalR_refusesAZeroRate() public {
        vm.expectRevert(Errors.ExitMath__ZeroRate.selector);
        ExitMath.optimalR(1_000e18, X_R, Y_F, 0);
    }

    /// @dev Differential oracle. The reference does NOT evaluate the closed form: it
    /// bisects the split identity, so a mistake in the algebra from identity to root shows
    /// up as disagreement rather than being reproduced on both sides.
    function test_differential_optimalR() public {
        uint256[3] memory exits = [uint256(1_000e18), 25_000e18, 250_000e18];
        for (uint256 i = 0; i < exits.length; i++) {
            uint256 got = ExitMath.optimalR(exits[i], X_R, Y_F, P_R);
            uint256 want = _ffi(exits[i], X_R, Y_F, P_R);
            assertApproxEqRel(got, want, 1e9, "the root agrees with the bisected identity");
        }
    }

    function Math_mulDiv(uint256 a, uint256 b, uint256 d) internal pure returns (uint256) {
        return (a * b) / d;
    }

    function _ffi(uint256 exitF, uint256 xR, uint256 yF, uint256 pR) internal returns (uint256) {
        string[] memory inputs = new string[](6);
        inputs[0] = "python3";
        inputs[1] = "test/differential/exit_math.py";
        inputs[2] = vm.toString(exitF);
        inputs[3] = vm.toString(xR);
        inputs[4] = vm.toString(yF);
        inputs[5] = vm.toString(pR);
        return abi.decode(vm.ffi(inputs), (uint256));
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                        tryOptimalR                         */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The two copies are called through the contract so a revert is catchable
    function _optimalR(uint256 exitF, uint256 xR, uint256 yF, uint256 pR) external pure returns (uint256) {
        return ExitMath.optimalR(exitF, xR, yF, pR);
    }

    function _tryOptimalR(uint256 exitF, uint256 xR, uint256 yF, uint256 pR) external pure returns (bool, uint256) {
        return ExitMath.tryOptimalR(exitF, xR, yF, pR);
    }

    /// @dev Up to 1e12 tokens of fiat and reserves and a rate up to 1e6 fiat per redemption token, tryOptimalR never
    /// reverts and gives the root optimalR gives; on a zero rate it reports not ok where optimalR refuses
    function test_fuzz_tryOptimalR_agreesWithOptimalR(uint256 exitF, uint256 xR, uint256 yF, uint256 pR) public view {
        exitF = bound(exitF, 0, 1e30);
        xR = bound(xR, 0, 1e30);
        yF = bound(yF, 0, 1e30);
        pR = bound(pR, 0, 1e24);
        (bool ok, uint256 r) = this._tryOptimalR(exitF, xR, yF, pR);
        try this._optimalR(exitF, xR, yF, pR) returns (uint256 expected) {
            assertTrue(ok, "optimalR solved, so tryOptimalR reports ok");
            assertEq(r, expected, "and gives the same root");
        } catch {
            assertFalse(ok, "optimalR refused, so tryOptimalR reports not ok");
            assertEq(r, 0, "with a zero root");
        }
    }

    /// @dev A nonzero rate always sizes: tryOptimalR reports not ok only for a zero rate
    function test_fuzz_tryOptimalR_aNonzeroRateAlwaysSizes(uint256 exitF, uint256 xR, uint256 yF, uint256 pR)
        public
        view
    {
        exitF = bound(exitF, 0, 1e30);
        xR = bound(xR, 0, 1e30);
        yF = bound(yF, 0, 1e30);
        pR = bound(pR, 1, 1e24);
        (bool ok,) = this._tryOptimalR(exitF, xR, yF, pR);
        assertTrue(ok, "a nonzero rate always sizes");
    }

    /// @dev The old root overflowed once exitF + yF + pR x xR passed about 3.4e38; the exact root does not, so
    /// both copies now size that input. They still revert on arithmetic overflow, here when exitF scaled by
    /// 1e18 passes 2^255, which is exitF above about 5.8e58
    function test_tryOptimalR_sizesWhereTheOldRootOverflowedAndRevertsOnlyAtTheScaledLimit() public {
        (bool ok, uint256 r) = this._tryOptimalR(4e38, WAD, WAD, WAD);
        assertTrue(ok, "4e38 sizes");
        assertEq(r, this._optimalR(4e38, WAD, WAD, WAD), "both copies give the same root");
        assertLt(r, WAD, "the root stays below the reserve");
        (ok,) = this._tryOptimalR(5e58, WAD, WAD, WAD);
        assertTrue(ok, "5e58 still sizes");
        vm.expectRevert(abi.encodeWithSignature("Panic(uint256)", uint256(0x11)));
        this._tryOptimalR(2e59, WAD, WAD, WAD);
        vm.expectRevert(abi.encodeWithSignature("Panic(uint256)", uint256(0x11)));
        this._optimalR(2e59, WAD, WAD, WAD);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:*/
    /*                    Exact root, admitted rates               */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Reference root by bisection on the exact rational cost, with no rounding inside it: the largest
    /// whole x below xR whose cost, yF*x/(xR - x) + x*pR/1e18, fits exitF. Inputs are bounded by the callers
    /// so that every product here fits 256 bits
    function _bisect(uint256 exitF, uint256 xR, uint256 yF, uint256 pR) internal pure returns (uint256) {
        uint256 lo = 0;
        uint256 hi = xR - 1;
        while (lo < hi) {
            uint256 mid = lo + (hi - lo + 1) / 2;
            bool fits = yF * mid * WAD + mid * pR * (xR - mid) <= exitF * WAD * (xR - mid);
            if (fits) lo = mid;
            else hi = mid - 1;
        }
        return lo;
    }

    /// @dev Over every rate the gate admits and supplies up to 100 million tokens, the root is never above the
    /// exact bisected root, so the holder is never paid more than the fiat committed buys. With a fiat reserve
    /// of at least one token it equals that root or sits one wei below it. With a sub-token fiat reserve
    /// against a large redemption reserve the root can sit further below, which pays the holder less, never more
    function test_fuzz_optimalR_matchesTheExactRootOverTheAdmittedRates(
        uint256 exitF,
        uint256 xR,
        uint256 yF,
        uint256 pR
    ) public pure {
        pR = bound(pR, 1e18 + 1, 100_000e18 - 1);
        xR = xR % DUST_ONE_IN == 0 ? bound(xR >> 8, 1, 1e18 - 1) : bound(xR, 1e18, 1e26);
        bool dustFiat = yF % DUST_ONE_IN == 0;
        yF = dustFiat ? bound(yF >> 8, 1, 1e18 - 1) : bound(yF, 1e18, 1e27);
        exitF = bound(exitF, 1, 2e27);
        uint256 want = _bisect(exitF, xR, yF, pR);
        uint256 got = ExitMath.optimalR(exitF, xR, yF, pR);
        assertLe(got, want, "never above the exact root");
        if (!dustFiat) assertGe(got + 1, want, "and at most one wei below it");
    }

    /// @dev The same agreement with reserves in the shape genesis produces at the admitted rate: the fiat
    /// reserve is the redemption reserve at that rate, less a premium of up to 60%
    function test_fuzz_optimalR_matchesTheExactRootAtGenesisShapes(
        uint256 rateSeed,
        uint256 supplySeed,
        uint256 premiumSeed,
        uint256 exitSeed
    ) public pure {
        uint256 pR = bound(rateSeed, 1e18 + 1, 100_000e18 - 1);
        uint256 xR = supplySeed % DUST_ONE_IN == 0 ? bound(supplySeed >> 8, 1, 1e18 - 1) : bound(supplySeed, 1e18, 1e26);
        uint256 yF = Math_mulDiv(xR, pR, WAD) * bound(premiumSeed, 4_000, 10_000) / 10_000;
        uint256 exitF = bound(exitSeed, 1, Math_mulDiv(xR, pR, WAD) * 2);
        uint256 want = _bisect(exitF, xR, yF, pR);
        uint256 got = ExitMath.optimalR(exitF, xR, yF, pR);
        assertLe(got, want, "never above the exact root");
        assertGe(got + 1, want, "and at most one wei below it");
    }

    /// @dev tryOptimalR gives optimalR's root over the admitted rates and large supplies
    function test_fuzz_tryOptimalR_matchesOptimalROverTheAdmittedRates(
        uint256 exitF,
        uint256 xR,
        uint256 yF,
        uint256 pR
    ) public pure {
        pR = bound(pR, 1e18 + 1, 100_000e18 - 1);
        xR = bound(xR, 1e18, 1e30);
        yF = bound(yF, 1e18, 1e33);
        exitF = bound(exitF, 1, 1e33);
        (bool ok, uint256 r) = ExitMath.tryOptimalR(exitF, xR, yF, pR);
        assertTrue(ok);
        assertEq(r, ExitMath.optimalR(exitF, xR, yF, pR));
        assertLt(r, xR, "the pool is never emptied");
    }

    /// @dev An exact-input exit settles at both ends of the admitted range: the swap leg plus the exercise
    /// leg spend the fiat committed, to within the rounding of one redemption-token wei at each leg
    function test_optimalR_settlesAtTheEdgesOfTheAdmittedRange() public pure {
        uint256[2] memory rates = [uint256(1e18 + 1), 100_000e18 - 1];
        for (uint256 i = 0; i < rates.length; i++) {
            uint256 pR = rates[i];
            uint256 xR = 1_000_000e18;
            uint256 yF = Math_mulDiv(xR, pR, WAD) * 95 / 100;
            uint256 exitF = Math_mulDiv(xR, pR, WAD) / 100;
            uint256 x = ExitMath.optimalR(exitF, xR, yF, pR);
            assertGt(x, 0, "an exit sizes");
            assertLt(x, xR, "inside the pool");
            uint256 spent = Math_mulDiv(yF, x, xR - x) + Math_mulDiv(x, pR, WAD);
            assertLe(spent, exitF, "never spends more than committed");
            assertApproxEqRel(spent, exitF, 1e9, "and spends all of it");
        }
    }

    /// @dev With no fiat reserve the swap leg is free and a large exit could take the whole redemption
    /// reserve; the root stops one wei short of it, as the bisected root does, and an empty reserve sizes to zero
    function test_optimalR_stopsOneWeiShortOfTheWholeReserve() public pure {
        assertEq(ExitMath.optimalR(1e30, 1_000e18, 0, 5e18), 1_000e18 - 1, "one wei short of the reserve");
        assertEq(_bisect(1e30, 1_000e18, 0, 5e18), 1_000e18 - 1, "as the exact root");
        assertEq(ExitMath.optimalR(1e30, 0, 0, 5e18), 0, "an empty reserve sizes to zero");
    }

    /// @dev Cyfrin's low-rate witness (rate 1,000 wei, now refused by the gate): the old root floored the
    /// discriminant and returned 425,000e18, a root costing more than ten times the fiat committed. The
    /// exact root costs the fiat committed
    function test_optimalR_lowRateWitnessIsExact() public pure {
        uint256 exitF = 100_000_000;
        uint256 xR = 500_000e18;
        uint256 yF = 250_000_000;
        uint256 pR = 1000;
        uint256 got = ExitMath.optimalR(exitF, xR, yF, pR);
        assertLe(got, _bisect(exitF, xR, yF, pR), "never above the exact root");
        assertGe(got + 1, _bisect(exitF, xR, yF, pR));
        assertLt(got, 100_000e18, "far from the old 425,000e18");
    }

    /// @dev Cyfrin's high-rate witness (rate 3.4e38, now refused by the gate): the old root panicked. The
    /// exact root sizes it
    function test_optimalR_highRateWitnessSizes() public pure {
        uint256 got = ExitMath.optimalR(7e37, 1.8e18, 1.8e37, 3.4e38);
        assertLe(got, _bisect(7e37, 1.8e18, 1.8e37, 3.4e38), "never above the exact root");
        assertGe(got + 1, _bisect(7e37, 1.8e18, 1.8e37, 3.4e38));
        assertEq(got, 0.199291083105453097e18, "the exact root");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:*/
    /*                  Never above, shifted terms                 */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev True when x is at or below the exact smaller root: its exact cost fits exitF. Cheaper than a
    /// bisection, so it holds at the 1e27 supplies where terms are shifted. Inputs are bounded by the
    /// callers so that every product fits 256 bits
    function _atOrBelowRoot(uint256 x, uint256 exitF, uint256 xR, uint256 yF, uint256 pR) internal pure returns (bool) {
        return yF * WAD * x + pR * x * (xR - x) <= exitF * WAD * (xR - x);
    }

    /// @dev Reserves up to 1e9 tokens, the pool price down to a trillionth of the rate, and exits from one wei
    /// to one and a half times the reserve's exercise value, or the full-exit shape: every term is shifted
    /// here, and the root is never above the exact root
    function test_fuzz_optimalR_neverAboveTheExactRootWhenTermsAreShifted(
        uint256 xRSeed,
        uint256 pRSeed,
        uint256 ratioSeed,
        uint256 exitSeed,
        bool fullExit
    ) public pure {
        uint256 pR = bound(pRSeed, 1e18 + 1, 100_000e18 - 1);
        uint256 xR = bound(xRSeed, 1e18, 1e27);
        uint256 exercise = Math_mulDiv(pR, xR, WAD);
        uint256 yF = exercise / bound(ratioSeed, 1, 1e12);
        if (yF == 0) yF = 1;
        uint256 exitF = fullExit && exercise > yF ? exercise - yF : bound(exitSeed, 1, exercise + exercise / 2);
        uint256 got = ExitMath.optimalR(exitF, xR, yF, pR);
        assertTrue(_atOrBelowRoot(got, exitF, xR, yF, pR), "never above the exact root");
    }

    /// @dev A full exit of a redemption reserve of 1e9 tokens at rate 5 against a fiat reserve a billionth
    /// of its exercise value: the shifted floors used to put the root one wei above the exact root
    function test_optimalR_neverAboveTheExactRootAtARateOf5WithABillionTokens() public pure {
        uint256 exitF = 4_999_999_999_999_999_995_130_661_829;
        uint256 xR = 1e27;
        uint256 yF = 4_869_338_171;
        uint256 pR = 5e18;
        uint256 got = ExitMath.optimalR(exitF, xR, yF, pR);
        assertTrue(_atOrBelowRoot(got, exitF, xR, yF, pR), "never above the exact root");
    }

    /// @dev The same at rate 1,333 with 100 million tokens and a fiat reserve of 126,615 wei: the shifted
    /// floors used to put the root 45 wei above the exact root
    function test_optimalR_neverAboveTheExactRootAtARateOf1333WithAHundredMillionTokens() public pure {
        uint256 exitF = 133_299_999_999_999_999_999_999_873_385;
        uint256 xR = 1e26;
        uint256 yF = 126_615;
        uint256 pR = 1333e18;
        uint256 got = ExitMath.optimalR(exitF, xR, yF, pR);
        assertTrue(_atOrBelowRoot(got, exitF, xR, yF, pR), "never above the exact root");
    }

    /// @dev The root is at or below the exact root given, and within ten billion wei of it
    function _checkExactRootAtAHugeReserve(uint256 exitF, uint256 xR, uint256 yF, uint256 pR, uint256 exactRoot)
        internal
        pure
    {
        uint256 got = ExitMath.optimalR(exitF, xR, yF, pR);
        assertLe(got, exactRoot, "never above the exact root");
        assertLe(exactRoot - got, 1e10, "and within ten billion wei of it, out of more than 1e45");
    }

    /// @dev Reserves of more than 1e27 tokens, with every term an exact multiple of the shift so the
    /// shift drops no remainder that could cover the square root's rounding. The exact roots come from exact
    /// integer arithmetic offline. At rate 5 the root sits 367,635,441 wei below the exact root, out of more
    /// than 1e45
    function test_optimalR_neverAboveTheExactRootAtAHugeReserveAtARateOf5() public pure {
        _checkExactRootAtAHugeReserve(
            16_339_362_161_124_374_986_606_566_482_459_602_502_341_885_952,
            2_573_127_899_389_665_352_221_506_532_707_116_032_009_961_472,
            9_572_035_785_729_555_110_264_004_300_702_017_575_207_305_216,
            5e18,
            1_303_226_593_155_877_859_347_119_393_351_748_267_344_064_760
        );
    }

    /// @dev The same at rate 1,333, where the shift is 102 bits
    function test_optimalR_neverAboveTheExactRootAtAHugeReserveAtARateOf1333() public pure {
        _checkExactRootAtAHugeReserve(
            4_583_825_251_822_036_091_905_125_492_450_673_684_000_182_108_160,
            2_750_982_896_817_426_011_645_986_792_168_446_321_980_604_416,
            1_932_540_726_168_170_416_347_200_907_616_447_708_667_454_685_184,
            1333e18,
            1_554_672_832_348_447_628_727_116_587_206_603_132_784_958_476
        );
    }

    /// @dev The same with an exit that is not a multiple of the shift, at rate 5: the exit's remainder is
    /// dropped by the shift and the root must still not exceed the exact root
    function test_optimalR_neverAboveTheExactRootAtAHugeReserveWithAnUnalignedExit() public pure {
        _checkExactRootAtAHugeReserve(
            38_312_069_574_361_711_440_511_255_901_035_206_279_157_933_670,
            6_439_003_289_808_690_998_405_253_092_610_959_038_513_938_432,
            1_191_215_608_614_607_834_704_971_821_072_339_637_886_779_392,
            5e18,
            5_731_721_626_469_790_757_465_306_725_035_279_046_330_362_322
        );
    }

    /// @dev A redemption reserve of about 9.7e14 tokens with no fiat reserve and pR*xR one above a multiple
    /// of the shift: the root equals the exact floor root only when the second term of the denominator rounds
    /// up. Shifting it down puts the root one wei above the exact root. The exact root comes from exact integer
    /// arithmetic offline, and the product check below fits 256 bits
    function test_optimalR_aTermRoundsUpWitness() public view {
        uint256 exitF = 6_659_861_380_442_259_987_265_988_912_899_686_400;
        uint256 xR = 971_365_940_039_165_236_890_351_637_710_205;
        uint256 pR = 6_856_181_698_293_576_164_395;
        uint256 exactRoot = 971_365_940_039_165_236_890_334_703_404_442;
        assertEq(ExitMath.optimalR(exitF, xR, 0, pR), exactRoot, "the exact root");
        (bool ok, uint256 r) = this._tryOptimalR(exitF, xR, 0, pR);
        assertTrue(ok, "a nonzero rate sizes");
        assertEq(r, exactRoot, "tryOptimalR gives the same root");
        assertTrue(_atOrBelowRoot(exactRoot, exitF, xR, 0, pR), "the exact root is at or below the exact root");
        assertFalse(_atOrBelowRoot(exactRoot + 1, exitF, xR, 0, pR), "one wei more is above it");
    }

    /// @dev The denominator multiplication is checked. Here only the denominator overflows: a fiat reserve
    /// past 2^255 with a small exit, and a redemption reserve whose exercise value passes 2^255 at the
    /// highest rate. Each must revert on arithmetic overflow instead of wrapping into a small root
    function test_optimalR_denominatorOnlyOverflowReverts() public {
        vm.expectRevert(abi.encodeWithSignature("Panic(uint256)", uint256(0x11)));
        this._optimalR(WAD, WAD, 6e58, WAD);
        vm.expectRevert(abi.encodeWithSignature("Panic(uint256)", uint256(0x11)));
        this._optimalR(WAD, 1e54, WAD, 1e23);
        vm.expectRevert(abi.encodeWithSignature("Panic(uint256)", uint256(0x11)));
        this._tryOptimalR(WAD, WAD, 6e58, WAD);
        vm.expectRevert(abi.encodeWithSignature("Panic(uint256)", uint256(0x11)));
        this._tryOptimalR(WAD, 1e54, WAD, 1e23);
    }
}
