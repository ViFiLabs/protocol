// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {ExitMath} from "src/math/ExitMath.sol";

/// @notice Canon Definition 7's optimal-redemption root. Pure, so no fork and no RPC.
contract ExitMathTest is Test {
    uint256 internal constant WAD = 1e18;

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
        vm.expectRevert(ExitMath.ZeroRate.selector);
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
}
