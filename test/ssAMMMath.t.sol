// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {stdError} from "@forge-std/StdError.sol";
import {ssAMMMath} from "src/math/ssAMMMath.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {Errors} from "src/utils/Errors.sol";

/// @notice The stableswap invariant, pinned against a closed form, a round trip, D
/// conservation across a swap, and the amplification ordering a constant-product curve
/// cannot produce. Pure -- no fork, no RPC. The last two tests differ: they cross-check
/// against an independent 50-digit mpmath reference over FFI, catching fixed-point drift
/// that an internal round trip cannot see.
contract ssAMMMathTest is Test {
    /// @dev At equal reserves the invariant degenerates: D is exactly the sum,
    /// for every A. This is the one point with a closed form, so it pins the
    /// solver against arithmetic rather than against itself.
    function test_d_atBalancedReservesIsTheSum() public pure {
        assertEq(ssAMMMath.d(1000e18, 1000e18, 100), 2000e18, "D == x + y at parity");
        assertEq(ssAMMMath.d(1e18, 1e18, 1), 2e18, "and it does not depend on A");
    }

    /// @dev The round trip: y(x, d(x,y)) must return the y we started from.
    function test_y_invertsD() public pure {
        uint256 dd = ssAMMMath.d(900e18, 1100e18, 100);
        assertApproxEqAbs(ssAMMMath.y(900e18, dd, 100), 1100e18, 1e6, "y inverts D");
    }

    /// @dev A swap moves reserves along the curve, so D is conserved. This is the
    /// property the hook depends on and the one a wrong solver breaks.
    function test_d_isConservedAcrossTheCurve() public pure {
        uint256 dd = ssAMMMath.d(1000e18, 1000e18, 100);
        uint256 y1 = ssAMMMath.y(1200e18, dd, 100);
        assertApproxEqRel(ssAMMMath.d(1200e18, y1, 100), dd, 1e12, "D conserved");
    }

    /// @dev Higher A is a flatter curve, so the same trade costs less slippage.
    /// Asserted as an ordering, which a constant-product implementation fails.
    function test_higherAmplificationIsFlatter() public pure {
        uint256 dLo = ssAMMMath.d(1000e18, 1000e18, 10);
        uint256 dHi = ssAMMMath.d(1000e18, 1000e18, 1000);
        uint256 outLo = 1000e18 - ssAMMMath.y(1100e18, dLo, 10);
        uint256 outHi = 1000e18 - ssAMMMath.y(1100e18, dHi, 1000);
        assertGt(outHi, outLo, "A=1000 gives more out than A=10 for the same in");
    }

    /// @dev Differential oracle for `d`: an independent 50-digit mpmath Newton solve
    /// (test/differential/ssamm_math.py), not a restatement of the on-chain iteration,
    /// cross-checked at a handful of reserve ratios and amplifications.
    function test_differential_d() public {
        uint256[5] memory xs = [uint256(1000e18), 900e18, 1000e18, 1000e18, 5_000e18];
        uint256[5] memory ys = [uint256(1000e18), 1100e18, 1000e18, 1000e18, 3_000e18];
        uint256[5] memory as_ = [uint256(100), 100, 10, 1000, 50];

        for (uint256 i = 0; i < xs.length; i++) {
            uint256 got = ssAMMMath.d(xs[i], ys[i], as_[i]);
            uint256 want = _ffi("d", xs[i], ys[i], as_[i]);
            assertApproxEqRel(got, want, 1e6, "D agrees with mpmath to 1e-12 relative");
        }
    }

    /// @dev Differential oracle for `y`, fed D values this same on-chain solver produced --
    /// the object under test is the y-solver, not a second D computation.
    function test_differential_y() public {
        uint256[3] memory as_ = [uint256(100), 10, 1000];
        uint256[3] memory xs = [uint256(1200e18), 800e18, 1050e18];

        for (uint256 i = 0; i < as_.length; i++) {
            uint256 dd = ssAMMMath.d(1000e18, 1000e18, as_[i]);
            uint256 got = ssAMMMath.y(xs[i], dd, as_[i]);
            uint256 want = _ffi("y", xs[i], dd, as_[i]);
            assertApproxEqRel(got, want, 1e6, "y agrees with mpmath to 1e-12 relative");
        }
    }

    /// @dev ssAMMMath__DidNotConverge is reachable under the REAL 255-iteration cap, not just under a
    /// cap tampered down to prove the guard exists. Found by exploratory fuzzing: at a
    /// ~1e8:1 reserve skew and A=404, `d`'s Newton solve does not close to within 1 wei in
    /// 255 steps and reverts, rather than returning a half-converged value. Pinned exactly
    /// as found -- this is the counterexample, not a synthesized one.
    function test_d_revertsAtExtremeSkew() public {
        vm.expectRevert(Errors.ssAMMMath__DidNotConverge.selector);
        ssAMMMath.d(99999999000000000000002440, 1000000000000000000, 404);
    }

    /// @dev A second, distinct failure mode found by exploratory fuzzing of `y` alone: an
    /// (x, dInvariant, a) triple where dInvariant is enormous relative to x -- a pair
    /// `d` could never itself produce (D <= S always), but that `y` has no way to refuse,
    /// since dInvariant arrives as a free input. Before this fix it raised a bare
    /// Panic(0x11) from inside Math.mulDiv, indistinguishable from a genuine defect.
    /// Pinned exactly as found.
    function test_y_revertsOutOfDomain() public {
        vm.expectRevert(Errors.ssAMMMath__OutOfDomain.selector);
        ssAMMMath.y(1, 129235283466363132073419459699, 993561);
    }

    /// @dev The iterate's own bound: `c` and `b` are representable at this pair, but `y` seeds
    /// at `D = 1e39`, above `2**128`, so squaring it would overflow. It refuses by name.
    function test_y_refusesAnIterateBeyondUint128() public {
        vm.expectRevert(Errors.ssAMMMath__OutOfDomain.selector);
        ssAMMMath.y(1e40, 1e39, 100);
    }

    /// @dev `y` squares its iterate with a plain multiply behind a `uint128` bound, where it used
    /// `mulDiv(yy, yy, 1)` behind mulDiv's own overflow check. The two refuse exactly the same
    /// iterates, so over any input they return the same root or both revert. `_yMulDiv` is the
    /// previous implementation, kept here verbatim as the reference. The bounds reach past
    /// `2**128` so the refusal branch is exercised, not only the solve.
    function test_fuzz_y_plainSquareMatchesMulDiv(uint256 x, uint256 dInvariant, uint256 a) public view {
        x = bound(x, 1, 1e40);
        dInvariant = bound(dInvariant, 1, 1e40);
        a = bound(a, 1, 10_000);

        (bool okNew, bytes memory retNew) = address(this).staticcall(abi.encodeCall(this.yNew, (x, dInvariant, a)));
        (bool okOld, bytes memory retOld) = address(this).staticcall(abi.encodeCall(this.yMulDiv, (x, dInvariant, a)));

        assertEq(okNew, okOld, "both solve or both refuse");
        assertEq(retNew, retOld, "the same root, or the same revert");
    }

    function yNew(uint256 x, uint256 dInvariant, uint256 a) external pure returns (uint256) {
        return ssAMMMath.y(x, dInvariant, a);
    }

    function yMulDiv(uint256 x, uint256 dInvariant, uint256 a) external pure returns (uint256) {
        uint256 ann = a * 4;
        uint256 c = dInvariant;
        c = _refMulDiv(c, dInvariant, x * 2);
        c = _refMulDiv(c, dInvariant, ann * 2);
        uint256 b = x + dInvariant / ann;

        uint256 yy = dInvariant;
        for (uint256 i = 0; i < 255; i++) {
            uint256 yPrev = yy;
            yy = (_refMulDiv(yy, yy, 1) + c) / (2 * yy + b - dInvariant);
            if (yy > yPrev ? yy - yPrev <= 1 : yPrev - yy <= 1) return yy;
        }
        revert Errors.ssAMMMath__DidNotConverge();
    }

    function _refMulDiv(uint256 p, uint256 q, uint256 denominator) private pure returns (uint256) {
        (uint256 high,) = Math.mul512(p, q);
        if (high != 0 && denominator <= high) revert Errors.ssAMMMath__OutOfDomain();
        return Math.mulDiv(p, q, denominator);
    }

    /*  tryD: the invariant read that never reverts  */

    /// @dev A pool with either reserve at zero has no invariant to settle on: it reads zero and is not an error
    function test_tryD_aZeroReserveReadsZero() public pure {
        (bool ok, uint256 dd) = ssAMMMath.tryD(0, 0, 100);
        assertTrue(ok);
        assertEq(dd, 0, "an empty pool");
        (ok, dd) = ssAMMMath.tryD(0, 5e18, 100);
        assertTrue(ok);
        assertEq(dd, 0, "a pool holding only its second leg");
        (ok, dd) = ssAMMMath.tryD(5e18, 0, 100);
        assertTrue(ok);
        assertEq(dd, 0, "a pool holding only its first leg");
    }

    /// @dev Where d reverts on a zero reserve, tryD reads zero. The panic d raises is what the core's theta read
    /// would have met in a one-sided pool
    function test_d_revertsOnAZeroReserveWhereTryDReadsZero() public {
        vm.expectRevert(stdError.divisionError);
        this.dExt(0, 5e18, 100);
        vm.expectRevert(stdError.divisionError);
        this.dExt(5e18, 0, 100);
    }

    function test_tryD_matchesDAtParity() public pure {
        (bool ok, uint256 dd) = ssAMMMath.tryD(1000e18, 1000e18, 100);
        assertTrue(ok);
        assertEq(dd, 2000e18, "D == x + y at parity");
        (ok, dd) = ssAMMMath.tryD(1e18, 1e18, 1);
        assertTrue(ok);
        assertEq(dd, 2e18, "and it does not depend on A");
    }

    /// @dev The counterexample test_d_revertsAtExtremeSkew pins: where d reverts ssAMMMath__DidNotConverge, tryD reports it
    /// unsettled and returns zero
    function test_tryD_isNotOkWhereDDoesNotConverge() public pure {
        (bool ok, uint256 dd) = ssAMMMath.tryD(99999999000000000000002440, 1000000000000000000, 404);
        assertFalse(ok, "the solver does not settle at this skew");
        assertEq(dd, 0);
    }

    /// @dev An intermediate value past 256 bits, and a zero amplification: where d would panic, tryD is not ok
    function test_tryD_isNotOkWhereDWouldOverflowOrDivideByZero() public {
        (bool ok,) = ssAMMMath.tryD(type(uint256).max, type(uint256).max, 100);
        assertFalse(ok, "the sum of the reserves overflows");
        vm.expectRevert(stdError.arithmeticError);
        this.dExt(type(uint256).max, type(uint256).max, 100);

        (ok,) = ssAMMMath.tryD(1e60, 1e18, 100);
        assertFalse(ok, "a product past 256 bits");
        vm.expectRevert(stdError.arithmeticError);
        this.dExt(1e60, 1e18, 100);

        (ok,) = ssAMMMath.tryD(1e18, 1e18, 0);
        assertFalse(ok, "a zero amplification");
        vm.expectRevert(stdError.arithmeticError);
        this.dExt(1e18, 1e18, 0);

        (ok,) = ssAMMMath.tryD(1e18, 1e18, type(uint256).max);
        assertFalse(ok, "an amplification whose Ann overflows");
        vm.expectRevert(stdError.arithmeticError);
        this.dExt(1e18, 1e18, type(uint256).max);
    }

    /// @dev tryD returns what d returns wherever d returns, and is not ok exactly where d reverts, over the
    /// reserves the hook can hold (a uint128 leg at a WAD scale up to 1e18) and amplifications past the factory's
    /// range. The bounds reach the overflow and non-convergence regions on purpose.
    function test_fuzz_tryD_agreesWithD(uint256 x, uint256 y, uint256 a, uint256 skew) public view {
        x = bound(x, 1, uint256(type(uint128).max) * 1e18);
        a = bound(a, 1, 1_100_000);
        // Half the runs keep the reserves within a bounded ratio, where the solver settles; the rest are free.
        if (skew % 2 == 0) {
            y = bound(y, Math.max(x / 1_000, 1), x * 1_000);
        } else {
            y = bound(y, 1, uint256(type(uint128).max) * 1e18);
        }

        (bool ok, uint256 got) = ssAMMMath.tryD(x, y, a);
        try this.dExt(x, y, a) returns (uint256 want) {
            assertTrue(ok, "tryD settles wherever d does");
            assertEq(got, want, "and returns the same value");
        } catch {
            assertFalse(ok, "tryD is not ok wherever d reverts");
            assertEq(got, 0);
        }
    }

    function dExt(uint256 x, uint256 y, uint256 a) external pure returns (uint256) {
        return ssAMMMath.d(x, y, a);
    }

    /*  the invariant never exceeds the sum of the reserves, so the sum is an upper bound for a read  */

    /// @dev Wherever the solver settles, D is at most x + y: the exact invariant is at most the sum for every
    /// amplification (the sum is where the curve's tangent at balance crosses), and the solver starts at the
    /// sum and falls to the root. Half the runs sit at tiny reserves, where the solver's integer rounding is
    /// largest against the sum; the rest span a uint128 leg at WAD, balanced and skewed
    function test_fuzz_tryD_neverExceedsTheSum(uint256 x, uint256 y, uint256 a, uint256 shape) public pure {
        a = bound(a, 1, 1_100_000);
        if (shape % 2 == 0) {
            x = bound(x, 1, 200);
            y = bound(y, 1, 200);
        } else if (shape % 4 == 1) {
            x = bound(x, 1, uint256(type(uint128).max) * 1e18);
            y = bound(y, Math.max(x / 1_000, 1), x * 1_000);
        } else {
            x = bound(x, 1, uint256(type(uint128).max) * 1e18);
            y = bound(y, 1, uint256(type(uint128).max) * 1e18);
        }

        (bool ok, uint256 dd) = ssAMMMath.tryD(x, y, a);
        if (ok) assertLe(dd, x + y, "D is at most the sum of the reserves");
    }

    /// @dev At parity the bound is tight, and a skewed pool sits strictly under it
    function test_tryD_isTheSumAtParityAndUnderItWhenSkewed() public pure {
        (bool ok, uint256 dd) = ssAMMMath.tryD(7e18, 7e18, 1000);
        assertTrue(ok);
        assertEq(dd, 14e18, "equal at parity");
        (ok, dd) = ssAMMMath.tryD(1e18, 40e18, 1000);
        assertTrue(ok);
        assertLt(dd, 41e18, "strictly under the sum when skewed");
    }

    /*  readD: the read that never reverts and never reads low  */

    /// @dev A pair the first order settles reads what tryD reads in that order
    function test_readD_readsTheKeyOrderWhenItSettles() public pure {
        (, uint256 want) = ssAMMMath.tryD(1000e18, 1100e18, 1000);
        assertEq(ssAMMMath.readD(1000e18, 1100e18, 1000), want);
        assertEq(ssAMMMath.readD(1000e18, 1000e18, 100), 2000e18, "and the sum at parity");
    }

    /// @dev The pool a dust Guarantor leaves after an accepted swap: its key order does not settle, its reverse
    /// order does, and the read is the reverse order's D, within 2 wei of the exact solve
    function test_readD_readsTheReverseOrderWhenOnlyItSettles() public {
        uint256 x = 107_774_134_207_793e12; // 6 dp leg at WAD
        uint256 y = 159_437_060_514_190_895_554;
        (bool okKey,) = ssAMMMath.tryD(x, y, 1000);
        (bool okRev, uint256 dRev) = ssAMMMath.tryD(y, x, 1000);
        assertFalse(okKey, "not vacuous: the key order does not settle");
        assertTrue(okRev, "and the reverse order does");

        uint256 got = ssAMMMath.readD(x, y, 1000);
        assertEq(got, dRev, "the read is the reverse order's D");
        assertGt(got, 0);
        assertApproxEqAbs(got, _ffi("d", x, y, 1000), 2, "within 2 wei of the exact solve");
        assertLe(got, x + y, "and under the sum");
    }

    /// @dev A pair neither order settles reads the sum of its reserves, which is at or above the exact invariant.
    /// The pair is a skew of 1e45 to 1: no pool the hook holds, since it refuses every state its own solve cannot
    /// settle, but the read is defined for any reserves
    function test_readD_readsTheSumWhenNeitherOrderSettles() public {
        uint256 x = 9_785_386_207_237_516_887_402_699_153_518_673e12;
        uint256 y = 8;
        (bool okKey,) = ssAMMMath.tryD(x, y, 100);
        (bool okRev,) = ssAMMMath.tryD(y, x, 100);
        assertFalse(okKey, "not vacuous: the key order does not settle");
        assertFalse(okRev, "nor does the reverse order");

        assertEq(ssAMMMath.readD(x, y, 100), x + y, "the read is the sum");
        assertGe(ssAMMMath.readD(x, y, 100), _ffi("d", x, y, 100), "which is not below the exact invariant");
    }

    /// @dev A pool with a reserve at zero reads zero in both orders and does not fall through to the sum; a sum
    /// past 256 bits, with nothing settling, reads the largest value rather than reverting
    function test_readD_zeroReserveReadsZeroAndAnOverflowingSumSaturates() public pure {
        assertEq(ssAMMMath.readD(0, 0, 1000), 0, "an empty pool");
        assertEq(ssAMMMath.readD(0, 5e18, 1000), 0, "a pool holding only its second leg");
        assertEq(ssAMMMath.readD(5e18, 0, 1000), 0, "a pool holding only its first leg");
        assertEq(ssAMMMath.readD(type(uint256).max, type(uint256).max, 1000), type(uint256).max, "a sum past 256 bits");
        assertEq(
            ssAMMMath.readD(1e18, 1e18, 0), 2e18, "a zero amplification settles in neither order and reads the sum"
        );
    }

    /// @dev Whatever the reserves and amplification, the read never reverts, takes the first order that settles,
    /// then the sum, and never exceeds the sum of the reserves
    function test_fuzz_readD_neverRevertsAndFollowsTheThreeSteps(uint256 x, uint256 y, uint256 a, uint256 shape)
        public
        pure
    {
        if (shape % 2 == 0) {
            x = bound(x, 0, uint256(type(uint128).max) * 1e18);
            y = bound(y, 0, uint256(type(uint128).max) * 1e18);
            a = bound(a, 0, 1_100_000);
        }

        uint256 got = ssAMMMath.readD(x, y, a);
        (bool okKey, uint256 dKey) = ssAMMMath.tryD(x, y, a);
        (bool okRev, uint256 dRev) = ssAMMMath.tryD(y, x, a);
        if (okKey) {
            assertEq(got, dKey, "the key order first");
        } else if (okRev) {
            assertEq(got, dRev, "then the reverse order");
        } else if (x <= type(uint256).max - y) {
            assertEq(got, x + y, "then the sum");
        } else {
            assertEq(got, type(uint256).max, "or the largest value when the sum overflows");
        }
        if (x <= type(uint256).max - y) assertLe(got, x + y, "never above the sum");
    }

    /// @dev The invariant against the exact solve, over the range a pool can hold: one raw unit of a 6-decimal
    /// leg to the top of a uint128 leg at WAD, balanced and skewed, at the amplification range the factory
    /// admits. Every row the on-chain solver settles agrees with the exact solution to its own 2 wei of
    /// stopping tolerance plus a part in 1e15 for the wei it loses to slow convergence on a skewed pool
    function test_differential_d_overTheAdmittedReserveRange() public {
        uint256[12] memory xs = [uint256(1e12), 1e12, 1e18, 1e18, 1e18, 3e18, 1e20, 1e24, 5e30, 1e38, 1e50, 3e56];
        uint256[12] memory ys = [uint256(1e12), 1e18, 1e18, 1e21, 1e24, 1e19, 1e20, 4e24, 1e31, 7e37, 1e50, 1e56];
        uint256[12] memory as_ = [uint256(1), 1000, 1, 100, 1000, 50, 999_999, 10, 1000, 5000, 999_999, 100];

        for (uint256 i = 0; i < xs.length; i++) {
            (bool ok, uint256 got) = ssAMMMath.tryD(xs[i], ys[i], as_[i]);
            assertTrue(ok, "the admitted rows all settle");
            uint256 want = _ffi("d", xs[i], ys[i], as_[i]);
            assertApproxEqAbs(got, want, 2 + want / 1e15, "D agrees with the exact solve");
        }
    }

    /// @dev The edge where the solver gives up. The pairs are skews of 1e4:1 at an amplification of 1, 1e6:1
    /// at 1, 1e7:1 at 100, 1e9:1 at 1000 (the shipped amplification) and 1e11:1 at 999,999, which Newton's
    /// method does not close in 255 steps. The edge is ragged, not a single ratio: skews of 1e3 and 1e5 settle at
    /// an amplification of 1, every power of ten up to 1e6 at 100, up to 1e5 at 1000 and up to 1e10 at 999,999
    /// (the pool's own swap refuses every state this solver cannot settle). Each pair has an
    /// exact invariant between 2*sqrt(x*y) and x + y, so it is a pool the maths can describe and only the
    /// solver's step cap refuses. tryD reports it unsettled and d reverts ssAMMMath__DidNotConverge
    function test_differential_d_atTheNonConvergenceEdge() public {
        uint256[5] memory xs = [uint256(1e22), 1e24, 1e25, 1e27, 1e29];
        uint256[5] memory ys = [uint256(1e18), 1e18, 1e18, 1e18, 1e18];
        uint256[5] memory as_ = [uint256(1), 1, 100, 1000, 999_999];

        for (uint256 i = 0; i < xs.length; i++) {
            (bool ok,) = ssAMMMath.tryD(xs[i], ys[i], as_[i]);
            assertFalse(ok, "the solver does not settle at this skew");
            vm.expectRevert(Errors.ssAMMMath__DidNotConverge.selector);
            this.dExt(xs[i], ys[i], as_[i]);

            uint256 want = _ffi("d", xs[i], ys[i], as_[i]);
            assertGe(want, 2 * Math.sqrt(xs[i] * ys[i]) - 1, "the exact invariant is at least 2*sqrt(xy)");
            assertLe(want, xs[i] + ys[i], "and at most x + y");
        }
    }

    function _ffi(string memory fn, uint256 x, uint256 other, uint256 a) internal returns (uint256) {
        string[] memory inputs = new string[](6);
        inputs[0] = "python3";
        inputs[1] = "test/differential/ssamm_math.py";
        inputs[2] = fn;
        inputs[3] = vm.toString(x);
        inputs[4] = vm.toString(other);
        inputs[5] = vm.toString(a);
        return abi.decode(vm.ffi(inputs), (uint256));
    }
}
