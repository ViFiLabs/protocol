// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {VARQ} from "src/libraries/VARQ.sol";
import {MockOracleGate} from "src/mocks/MockOracleGate.sol";
import {ExpansionHarness} from "test/utils/ExpansionHarness.sol";

/// @notice Suite for the VARQ pure maths: floor sqrt and the exit-quadratic
/// root (CM Def. 7) with protocol-favoring down-rounding. Three layers per the
/// house testing doctrine: boundary vectors, domain-bounded integer fuzz
/// (including the exact overshoot predicate derived from the quadratic), and a
/// live FFI differential against the mpmath reference in
/// test/differential/optimal_r.py.
contract VARQTest is Test {
    uint256 internal constant WAD = 1e18;
    uint256 internal constant SQRT_MAX = 340282366920938463463374607431768211455; // 2^128 - 1
    bytes32 internal constant CCY = keccak256("VARQ.stale.v1");

    /// @dev Chain-derived tolerance: one numerator unit is worth 1e18/(2*pR)
    /// root-wei, the m-floor costs at most one more, plus one per floor.
    function _tolerance(uint256 pR) internal pure returns (uint256) {
        return 2 + (3 * WAD) / (2 * pR);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                           sqrt                             */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_sqrt_edges() public pure {
        assertEq(VARQ.sqrt(0), 0);
        assertEq(VARQ.sqrt(1), 1);
        assertEq(VARQ.sqrt(3), 1);
        assertEq(VARQ.sqrt(4), 2);
        assertEq(VARQ.sqrt(15), 3);
        assertEq(VARQ.sqrt(16), 4);
        assertEq(VARQ.sqrt(1e36), 1e18);
        assertEq(VARQ.sqrt(type(uint256).max), SQRT_MAX);
    }

    function test_fuzz_sqrt_floorInvariant(uint256 x) public pure {
        uint256 s = VARQ.sqrt(x);
        assertLe(s * s, x, "s^2 <= x");
        if (s < SQRT_MAX) {
            assertGt((s + 1) * (s + 1), x, "(s+1)^2 > x");
        } else {
            assertEq(s, SQRT_MAX, "top of the sqrt range");
        }
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:*/
    /*                    staleness degradation                  */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev P_R = 18 and O_R = 20, so fresh issuance is 0.9 dU while a
    /// stale rate must bypass that funding curve and mint precisely at par.
    function test_issuance_staleRateMintsAtPar() public {
        ExpansionHarness h = new ExpansionHarness();
        vm.warp(1_000);
        h.seedExpansionState(CCY, 100e18, 1800e18, 100e18, 900e18, 20e18, 100e18, 0, 0);
        h.seedOracleTiming(CCY, 900, 99); // 1_000 > 900 + 99: stale

        h.expand(CCY, 10e18);

        assertEq(h.srOf(CCY), 110e18, "stale lambda = 1");
    }

    function test_issuance_stalenessThresholdIsStrictAndRecoveryIsImmediate() public {
        ExpansionHarness h = new ExpansionHarness();
        vm.warp(1_000);
        h.seedExpansionState(CCY, 100e18, 1800e18, 100e18, 900e18, 20e18, 100e18, 0, 0);
        h.seedOracleTiming(CCY, 900, 100); // equality is fresh

        h.expand(CCY, 10e18);
        assertEq(h.srOf(CCY), 109e18, "equal threshold remains fresh");

        // A real fresh acceptance clears degradation without a stored flag.
        h.seedExpansionState(CCY, 100e18, 1800e18, 100e18, 900e18, 20e18, 100e18, 0, 0);
        h.seedOracleTiming(CCY, 900, 99); // stale before the direct-door print
        MockOracleGate gate = new MockOracleGate();
        gate.setNextRate(20e18);
        h.seedPokeRegistration(CCY, address(1), address(gate));
        h.poke(CCY);
        h.expand(CCY, 10e18);
        assertEq(h.srOf(CCY), 109e18, "fresh acceptance recovers in this block");
    }

    function test_issuance_zeroStaleThresholdExpiresAfterAcceptanceSecond() public {
        ExpansionHarness h = new ExpansionHarness();
        vm.warp(1_000);
        h.seedExpansionState(CCY, 100e18, 1800e18, 100e18, 900e18, 20e18, 100e18, 0, 0);
        h.seedOracleTiming(CCY, 1_000, 0);
        h.expand(CCY, 10e18);
        assertEq(h.srOf(CCY), 109e18, "acceptance second itself is fresh");

        h.seedExpansionState(CCY, 100e18, 1800e18, 100e18, 900e18, 20e18, 100e18, 0, 0);
        vm.warp(1_001);
        h.seedOracleTiming(CCY, 1_000, 0);
        h.expand(CCY, 10e18);
        assertEq(h.srOf(CCY), 110e18, "later second is stale");
    }

    /// @dev The clamp has no history: final acceptance time and tauStale alone
    /// decide whether the deliberately non-equilibrium 0.9 lambda applies.
    function test_fuzz_issuance_degradationDependsOnlyOnFinalTiming(uint64 age, uint64 tauStale, uint256 dU) public {
        age = uint64(bound(age, 0, 1_000_000));
        tauStale = uint64(bound(tauStale, 0, 1_000_000));
        dU = bound(dU, 1, 100e18); // <= S_R, so fresh issuance is one 0.9 leg

        ExpansionHarness h = new ExpansionHarness();
        uint64 nowTs = 1_000_000;
        vm.warp(nowTs);
        h.seedExpansionState(CCY, 100e18, 1800e18, 100e18, 900e18, 20e18, 100e18, 0, 0);
        h.seedOracleTiming(CCY, nowTs - age, tauStale);

        h.expand(CCY, dU);

        uint256 minted = h.srOf(CCY) - 100e18;
        uint256 expected = age > tauStale ? dU : (dU * 9) / 10;
        assertEq(minted, expected, "strict final-timing degradation");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     optimalR vectors                       */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_optimalR_cmExampleThree() public pure {
        // Reference VFE: X_R = 100, Y_F = 1000, P_R = 18; exiting the entire
        // W_F = 500 obtains x(500) = (3300 - 2700)/36 = 16.66... (CM Ex. 3).
        assertEq(VARQ.optimalR(100e18, 1000e18, 18e18, 500e18), 16666666666666666666);
    }

    function test_optimalR_dustExitFloorsToZero() public pure {
        // one wei of exit fiat on a deep pool: the true root is sub-wei;
        // flooring to zero is the protocol-favoring direction and nothing
        // bricks downstream (the dust subtraction stays non-negative).
        assertEq(VARQ.optimalR(1_000_000e18, 129_000_000e18, 129e18, 1), 0);
    }

    function test_optimalR_zeroExitIsZero() public pure {
        assertEq(VARQ.optimalR(100e18, 1000e18, 18e18, 0), 0);
    }

    function test_optimalR_largeExitStaysBelowXr() public pure {
        // an exit far beyond circulating supply still lands strictly inside
        // the pool reserve (Lemma 2: the physical root lives in (0, X_R)).
        uint256 root = VARQ.optimalR(100e18, 1000e18, 18e18, 1_000_000e18);
        assertLt(root, 100e18);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                  optimalR integer fuzz                     */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Domain-aware bounds (house 13.2): plausible protocol states, and
    /// small enough that the exact overshoot predicate cannot overflow at
    /// full precision.
    function _boundInputs(uint256 xR, uint256 yF, uint256 pR, uint256 exitF)
        internal
        pure
        returns (uint256, uint256, uint256, uint256)
    {
        xR = bound(xR, 1e6, 1e27);
        yF = bound(yF, 1e6, 1e27);
        pR = bound(pR, 1e12, 1e21);
        exitF = bound(exitF, 1, 1e27);
        return (xR, yF, pR, exitF);
    }

    function test_fuzz_optimalR_rootStrictlyBelowXr(uint256 xR, uint256 yF, uint256 pR, uint256 exitF) public pure {
        (xR, yF, pR, exitF) = _boundInputs(xR, yF, pR, exitF);
        assertLt(VARQ.optimalR(xR, yF, pR, exitF), xR);
    }

    /// @dev The exact down-rounding predicate: multiplying the increasing exit
    /// function through by (xR - x) and 1e18 gives, for any x at or below the
    /// true root, xR*yF*1e18 + x*pR*(xR - x) <= (yF + exitF)*(xR - x)*1e18 —
    /// full precision, no division, so a single wei of overshoot fails it.
    function test_fuzz_optimalR_neverOvershoots(uint256 xR, uint256 yF, uint256 pR, uint256 exitF) public pure {
        (xR, yF, pR, exitF) = _boundInputs(xR, yF, pR, exitF);
        uint256 root = VARQ.optimalR(xR, yF, pR, exitF);
        uint256 lhs = xR * yF * WAD + root * pR * (xR - root);
        uint256 rhs = (yF + exitF) * (xR - root) * WAD;
        assertLe(lhs, rhs, "root overshot the true root");
    }

    function test_fuzz_optimalR_monotoneInExit(uint256 xR, uint256 yF, uint256 pR, uint256 e1, uint256 e2) public pure {
        (xR, yF, pR, e1) = _boundInputs(xR, yF, pR, e1);
        e2 = bound(e2, e1, 1e27);
        uint256 r1 = VARQ.optimalR(xR, yF, pR, e1);
        uint256 r2 = VARQ.optimalR(xR, yF, pR, e2);
        // the true root is strictly increasing in the exit; the floored chain
        // may jitter within the rounding tolerance, never more.
        assertGe(r2 + _tolerance(pR), r1, "monotonicity beyond rounding tolerance");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*              optimalR differential ( mpmath )              */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// forge-config: default.fuzz.runs = 64
    /// forge-config: pr.fuzz.runs = 128
    /// forge-config: ci.fuzz.runs = 256
    function test_fuzz_optimalR_differentialMpmath(uint256 xR, uint256 yF, uint256 pR, uint256 exitF) public {
        (xR, yF, pR, exitF) = _boundInputs(xR, yF, pR, exitF);
        string[] memory cmd = new string[](6);
        cmd[0] = "python3";
        cmd[1] = "test/differential/optimal_r.py";
        cmd[2] = vm.toString(xR);
        cmd[3] = vm.toString(yF);
        cmd[4] = vm.toString(pR);
        cmd[5] = vm.toString(exitF);
        uint256 ref = abi.decode(vm.ffi(cmd), (uint256));
        uint256 sol = VARQ.optimalR(xR, yF, pR, exitF);
        assertLe(sol, ref, "exceeded the high-precision root");
        assertLe(ref - sol, _tolerance(pR), "over-conservative beyond the chain tolerance");
    }
}
