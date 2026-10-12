// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {ssAMMMath} from "src/math/ssAMMMath.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";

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

    /// @dev DidNotConverge is reachable under the REAL 255-iteration cap, not just under a
    /// cap tampered down to prove the guard exists. Found by exploratory fuzzing: at a
    /// ~1e8:1 reserve skew and A=404, `d`'s Newton solve does not close to within 1 wei in
    /// 255 steps and reverts, rather than returning a half-converged value. Pinned exactly
    /// as found -- this is the counterexample, not a synthesized one.
    function test_d_revertsAtExtremeSkew() public {
        vm.expectRevert(ssAMMMath.DidNotConverge.selector);
        ssAMMMath.d(99999999000000000000002440, 1000000000000000000, 404);
    }

    /// @dev A second, distinct failure mode found by exploratory fuzzing of `y` alone: an
    /// (x, dInvariant, a) triple where dInvariant is enormous relative to x -- a pair
    /// `d` could never itself produce (D <= S always), but that `y` has no way to refuse,
    /// since dInvariant arrives as a free input. Before this fix it raised a bare
    /// Panic(0x11) from inside Math.mulDiv, indistinguishable from a genuine defect.
    /// Pinned exactly as found.
    function test_y_revertsOutOfDomain() public {
        vm.expectRevert(ssAMMMath.OutOfDomain.selector);
        ssAMMMath.y(1, 129235283466363132073419459699, 993561);
    }

    /// @dev The iterate's own bound: `c` and `b` are representable at this pair, but `y` seeds
    /// at `D = 1e39`, above `2**128`, so squaring it would overflow. It refuses by name.
    function test_y_refusesAnIterateBeyondUint128() public {
        vm.expectRevert(ssAMMMath.OutOfDomain.selector);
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
        revert ssAMMMath.DidNotConverge();
    }

    function _refMulDiv(uint256 p, uint256 q, uint256 denominator) private pure returns (uint256) {
        (uint256 high,) = Math.mul512(p, q);
        if (high != 0 && denominator <= high) revert ssAMMMath.OutOfDomain();
        return Math.mulDiv(p, q, denominator);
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
