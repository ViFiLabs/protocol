// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {ExpansionHarness} from "test/utils/ExpansionHarness.sol";
import {Dollars, Fiat} from "src/utils/Money.sol";
import {Errors} from "src/utils/Errors.sol";

/// @notice Suite for the expansion primitive (spec 3.1, CM 5.1): USDC in, fee
/// off the top, both legs minted at their rates, the minted R swapped forward,
/// all fiat to the caller.
/// @dev The reference VFE is CM's own (S_R = 100, S_F = 1800, so P_R = 18),
/// scaled to 18d. Every row here is a CM quantity, not an implementation
/// restatement: the suite fails if the contract and the treatise disagree.
contract ViFiCoreExpansionTest is Test {
    ExpansionHarness internal core;

    bytes32 internal constant CCY = bytes32((uint256(1) << 160) | uint256(0xc0ffee));

    uint256 internal constant WAD = 1e18;

    /// @dev The reference VFE, 18d. Pool reserves are chosen so the forward
    /// swap is exercised without dominating the row.
    uint256 internal constant SR = 100e18;
    uint256 internal constant SF = 1800e18;
    uint256 internal constant XR = 100e18;
    uint256 internal constant YF = 1800e18;
    uint256 internal constant OR_EQ = 18e18; // equilibrium: P_R = O_R = 18

    function setUp() public {
        core = new ExpansionHarness();
    }

    /// @dev Seeds the reference VFE at a chosen oracle rate and buffer. `cU` is
    /// set by seeding `sU = sR + cU`; the escrow follows I1 with empty buckets.
    function _seed(uint256 oR, uint256 cU, uint256 gammaBps, uint256 alphaBps) internal {
        core.seedExpansionState(CCY, SR, SF, XR, YF, oR, cU, gammaBps, alphaBps);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                  the base case ( no split )                */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev At equilibrium FR = 1, so lambda = 1 and no buffer moves: the
    /// simplest row, and the one every other case degenerates to.
    function test_expansion_atEquilibriumMintsBothLegsAtPar() public {
        _seed(OR_EQ, 5e18, 0, 0); // no fee, so the row is the pure CM identity
        uint256 dU = 10e18;

        uint256 outF = core.expand(CCY, dU);

        // CM 5.1: Delta_R = Delta_U * lambda = Delta_U (lambda = 1)
        assertEq(core.srOf(CCY), SR + dU, "S_R grew by Delta_U at lambda = 1");
        // Delta_F = Delta_U * O_R, and S_F grows only by the freshly minted fiat
        assertEq(core.sfOf(CCY), SF + (dU * OR_EQ) / WAD, "S_F grew by the mint only");
        assertEq(core.suOf(CCY), SR + 5e18 + dU, "S_U grew by Delta_U");

        // the user receives the mint plus the forward-swap output
        uint256 dR = dU;
        uint256 swapF = (YF * dR) / (XR + dR);
        assertEq(outF, (dU * OR_EQ) / WAD + swapF, "out = mint + swap");
        // Holdings do not book here: `wF` moves at take time, when the
        // caller's delta clears through `mint` (spec 5.1).
        assertEq(core.wFOf(CCY), SF - YF, "holdings unchanged until the take leg");
    }

    /// @dev The pool takes the minted R and gives up fiat: the vpAMM row.
    function test_expansion_forwardSwapMovesThePool() public {
        _seed(OR_EQ, 5e18, 0, 0);
        uint256 dU = 10e18;
        uint256 dR = dU;
        uint256 swapF = (YF * dR) / (XR + dR);

        core.expand(CCY, dU);

        assertEq(core.xrOf(CCY), XR + dR, "X_R took the minted R");
        assertEq(core.yfOf(CCY), YF - swapF, "Y_F gave up the swap output");
    }

    /// @dev The fee row: gamma off the top, split alpha to qU and beta to bU,
    /// with the escrow taking the gross.
    function test_expansion_feeSplitsAlphaAndBeta() public {
        _seed(OR_EQ, 5e18, 20, 6000); // gamma = 20 bps, alpha = 60% of it
        uint256 grossIn = 1000e18;

        core.expand(CCY, grossIn);

        uint256 fee = (grossIn * 20) / 10_000;
        uint256 alpha = (fee * 6000) / 10_000;
        assertEq(core.quOf(CCY), alpha, "alpha share to qU");
        assertEq(core.buOf(CCY), fee - alpha, "beta share to bU");
        assertEq(core.euOf(CCY), grossIn, "escrow takes the gross input");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    the funding rate                        */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Devaluation (O_R > P_R, FR < 1): issuance is throttled, so less R
    /// mints than USD enters and the above-par premium lands in C_U (CM I1).
    function test_expansion_devaluationThrottlesRAndGrowsBuffer() public {
        uint256 oR = 20e18; // P_R = 18 < O_R: FR = 0.9
        _seed(oR, 5e18, 0, 0);
        uint256 dU = 10e18;
        uint256 lambda = (18e18 * WAD) / oR; // FR, n = 1

        uint256 cuBefore = core.suOf(CCY) - core.srOf(CCY);
        core.expand(CCY, dU);

        assertEq(core.srOf(CCY), SR + (dU * lambda) / WAD, "R throttled to Delta_U * lambda");
        uint256 cuAfter = core.suOf(CCY) - core.srOf(CCY);
        assertGt(cuAfter, cuBefore, "the premium filled the buffer");
        assertEq(cuAfter - cuBefore, dU - (dU * lambda) / WAD, "Delta C_U = Delta_U (1 - lambda)");
    }

    /// @dev Strengthening (O_R < P_R, FR > 1) with buffer to spare: extra R is
    /// minted and the buffer pays for it.
    function test_expansion_strengtheningSubsidizesAndSpendsBuffer() public {
        uint256 oR = 17.5e18; // P_R = 18 > O_R: FR = 1.02857...
        _seed(oR, 5e18, 0, 0);
        uint256 dU = 10e18;
        uint256 lambda = (18e18 * WAD) / oR;

        uint256 cuBefore = core.suOf(CCY) - core.srOf(CCY);
        core.expand(CCY, dU);

        assertEq(core.srOf(CCY), SR + (dU * lambda) / WAD, "R subsidized to Delta_U * lambda");
        uint256 cuAfter = core.suOf(CCY) - core.srOf(CCY);
        assertLt(cuAfter, cuBefore, "the subsidy spent the buffer");
    }

    /// @dev CM Corollary 2: with lambda frozen at the pre-trade FR, a swap of
    /// exactly Delta^eq_U lands P_R' = O_R exactly. The sharpest single check
    /// that the rate arithmetic matches the treatise.
    function test_expansion_equilibriumSwapSizeLandsExactly() public {
        uint256 oR = 17.5e18;
        _seed(oR, 100e18, 0, 0); // ample buffer: no split interferes
        // Delta^eq_U = (S_F - O_R S_R) / (O_R (lambda - 1)) = 50 / 0.5 = 100
        uint256 dEq = 100e18;

        core.expand(CCY, dEq);

        uint256 prPost = (core.sfOf(CCY) * WAD) / core.srOf(CCY);
        assertApproxEqRel(prPost, oR, 1e12, "P_R' lands on O_R (Corollary 2)");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*       the crossing and the budget ( CM Def. 6, I2-I3 )     */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The cap: subsidized issuance never spends past C_U. A trade larger
    /// than C_U/(lambda-1) executes in two legs and lands the buffer at zero.
    /// @dev CM says "exactly zero" in exact arithmetic; under integer math the
    /// two floors (the cap, then the R mint) leave a wei or two unspent. The
    /// residue sits protocol-side, which is the correct direction: rounding it
    /// away would mint more R and spend buffer the trade had not earned.
    function test_expansion_budgetSplitLandsBufferAtZero() public {
        uint256 oR = 17.5e18;
        uint256 cU = 1e18; // full headroom (C_U) cost to reach parity is 2.857: the cap binds
        _seed(oR, cU, 0, 0);
        uint256 lambda = (18e18 * WAD) / oR;
        uint256 cap = (cU * WAD) / (lambda - WAD);

        core.expand(CCY, cap + 50e18); // well past the cap

        uint256 cuPost = core.suOf(CCY) - core.srOf(CCY);
        assertLe(cuPost, 2, "buffer spent to zero up to floor dust");
    }

    /// @dev Past the cap the remainder mints at lambda = 1, so R grows by the
    /// capped leg at the frozen rate plus the remainder at par.
    function test_expansion_splitRemainderMintsAtPar() public {
        uint256 oR = 17.5e18;
        uint256 cU = 1e18;
        _seed(oR, cU, 0, 0);
        uint256 lambda = (18e18 * WAD) / oR;
        uint256 cap = (cU * WAD) / (lambda - WAD);
        uint256 rem = 50e18;

        core.expand(CCY, cap + rem);

        uint256 expectedR = (cap * lambda) / WAD + rem;
        assertApproxEqAbs(core.srOf(CCY), SR + expectedR, 1e6, "capped leg at lambda, remainder at par");
    }

    /// @dev I3 on the devaluing side: the throttle grows the buffer, so no
    /// budget is in play, but the frozen lambda still holds only to the
    /// crossing. Delta^eq = S_R = 100 at n = 1; past it the remainder mints at
    /// par and the trade pins the rate. Worked example 2 of CM Cor. 2.
    function test_expansion_devaluationSplitsAtTheCrossing() public {
        uint256 oR = 20e18;
        _seed(oR, 0, 0, 0); // zero buffer: the devaluing split needs none
        uint256 dU = 10_000e18;

        core.expand(CCY, dU);

        // leg 1: 100 at lambda = 0.9 -> 90; leg 2: 9900 at par
        assertEq(core.srOf(CCY), SR + 9_990e18, "100 * 0.9 + 9900");
        // the crossing pins the rate: P_R' = 201800 / 10090 = 20 = O_R exactly
        assertEq((core.sfOf(CCY) * WAD) / core.srOf(CCY), oR, "P_R' = O_R exactly");
        // leg 1's throttle premium is the only buffer move: 100 - 90 = 10
        assertEq(core.suOf(CCY) - core.srOf(CCY), 10e18, "no budget moves past the crossing");
    }

    /// @dev I3 on the strengthening side with buffer to spare: the crossing
    /// binds before the budget wall (min picks Delta^eq = 100 over the cap of
    /// 175), the subsidy stops at equilibrium, and the buffer keeps everything
    /// past the headroom (`C_U`) cost to reach parity. Worked example 1 of CM Cor. 2.
    function test_expansion_strengtheningSplitsAtTheCrossing() public {
        uint256 oR = 17.5e18;
        uint256 cU = 5e18; // cap = 5 / 0.02857... = 175 > Delta^eq = 100
        _seed(oR, cU, 0, 0);
        uint256 lambda = (18e18 * WAD) / oR;
        uint256 dU = 150e18;

        core.expand(CCY, dU);

        // leg 1: 100 at the frozen lambda; leg 2: 50 at par
        assertEq(core.srOf(CCY), SR + (100e18 * lambda) / WAD + 50e18, "crossing leg plus par remainder");
        // the headroom (C_U) cost to reach parity is Delta^eq (lambda - 1) = 2.857..., not the available reserve
        uint256 spend = cU - (core.suOf(CCY) - core.srOf(CCY));
        assertApproxEqAbs(spend, (100e18 * (lambda - WAD)) / WAD, 2, "buffer pays the bill only");
        uint256 prPost = (core.sfOf(CCY) * WAD) / core.srOf(CCY);
        assertApproxEqAbs(prPost, oR, 1e3, "P_R' lands on O_R");
    }

    /// @dev The min() other way: a thin purse walls the trade before the
    /// crossing, so the split is the budget cap and the rate stops short of
    /// the oracle. The pre-I3 two-leg arithmetic is preserved bit-for-bit.
    function test_expansion_strengtheningBudgetBindsBeforeTheCrossing() public {
        uint256 oR = 17.5e18;
        uint256 cU = 1e18; // cap = 35 < Delta^eq = 100: the wall binds
        _seed(oR, cU, 0, 0);
        uint256 lambda = (18e18 * WAD) / oR;
        uint256 cap = (cU * WAD) / (lambda - WAD);
        uint256 rem = 50e18;

        core.expand(CCY, cap + rem);

        uint256 expectedR = (cap * lambda) / WAD + rem;
        assertApproxEqAbs(core.srOf(CCY), SR + expectedR, 1e6, "capped leg at lambda, remainder at par");
        uint256 prPost = (core.sfOf(CCY) * WAD) / core.srOf(CCY);
        assertGt(prPost, oR, "the wall stops the trade short of equilibrium");
    }

    /// @dev The devaluing boundary: dU exactly at Delta^eq is one leg, and the
    /// landing is exact in every quantity (all divisions are clean).
    function test_expansion_devaluationExactlyAtTheSplitIsOneLeg() public {
        uint256 oR = 20e18;
        _seed(oR, 0, 0, 0);

        core.expand(CCY, 100e18); // == Delta^eq = S_R

        assertEq(core.srOf(CCY), SR + 90e18, "one leg: 100 * 0.9");
        assertEq((core.sfOf(CCY) * WAD) / core.srOf(CCY), oR, "P_R' = 3800 / 190 = 20 exactly");
    }

    /// @dev The budget pause: with FR > 1 and the buffer already at (or within
    /// epsilon of) zero, issuance is unsubsidized outright - no split, no
    /// negative buffer.
    function test_expansion_emptyBufferMintsAtPar() public {
        _seed(17.5e18, 0, 0, 0);
        uint256 dU = 10e18;

        core.expand(CCY, dU);

        assertEq(core.srOf(CCY), SR + dU, "lambda = 1 with an empty purse");
        assertEq(core.suOf(CCY) - core.srOf(CCY), 0, "buffer stays at zero");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*            conservation ( CM Proposition 3 )               */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The P1 row, asserted directly: Delta E_U = Delta S_U + Delta Q_U +
    /// Delta B_U + Delta H_U. Holds for any input and any funding regime.
    function test_fuzz_expansion_conservesEscrow(uint256 grossIn, uint256 oR) public {
        grossIn = bound(grossIn, 1e12, 1_000_000e18);
        oR = bound(oR, 1e18, 100e18);
        _seed(oR, 5e18, 20, 6000);

        core.expand(CCY, grossIn);

        assertEq(core.euOf(CCY), grossIn, "escrow took the gross");
        assertEq(
            core.euOf(CCY),
            (core.suOf(CCY) - (SR + 5e18)) + core.quOf(CCY) + core.buOf(CCY) + core.huOf(CCY),
            "I1: Delta E_U = Delta S_U + Delta Q_U + Delta B_U + Delta H_U"
        );
    }

    /// @dev I2 in the fiat family: S_F = W_F + Y_F + Z_F. Expansion leaves it
    /// short by exactly what the caller is owed, because holdings book at take
    /// time (spec 5.1); the gap closes when `mint` clears the positive delta,
    /// which is why the identity is assertable only at lock close. Pinning the
    /// gap to `outF` is what proves the deferral is exact rather than lossy.
    function test_fuzz_expansion_deferredFiatGapEqualsTheCallerClaim(uint256 grossIn) public {
        grossIn = bound(grossIn, 1e12, 100_000e18);
        _seed(OR_EQ, 5e18, 20, 6000);

        uint256 outF = core.expand(CCY, grossIn);

        uint256 fiatSum = core.wFOf(CCY) + core.yfOf(CCY) + core.zfOf(CCY);
        assertEq(core.sfOf(CCY), fiatSum + outF, "the I2 gap is exactly the caller's claim");
    }

    /// @dev The buffer never goes negative, in any regime and at any size -
    /// the property the Def. 6 cap exists to guarantee.
    function test_fuzz_expansion_bufferNeverNegative(uint256 grossIn, uint256 oR, uint256 cU) public {
        grossIn = bound(grossIn, 1e12, 1_000_000e18);
        oR = bound(oR, 1e18, 100e18);
        cU = bound(cU, 0, 1000e18);
        _seed(oR, cU, 0, 0);

        core.expand(CCY, grossIn);

        assertGe(core.suOf(CCY), core.srOf(CCY), "S_U >= S_R throughout");
    }

    /// @dev I3's headline property: no trade pushes P_R through O_R at the
    /// frozen lambda, on either side, at any size, with any purse. Strengthening
    /// descends toward the oracle and stops at or above it; devaluation rises
    /// toward it and stops at or below. Tolerance covers the integer floors
    /// (hundreds of rate-wei at these bounds; 1e6 is 1e-12 relative).
    function test_fuzz_expansion_neverOvershootsOracle(uint256 grossIn, uint256 oR, uint256 cU) public {
        grossIn = bound(grossIn, 1e12, 1_000_000e18);
        oR = bound(oR, 1e18, 100e18);
        cU = bound(cU, 0, 1000e18);
        _seed(oR, cU, 0, 0);

        core.expand(CCY, grossIn);

        uint256 prPost = (core.sfOf(CCY) * WAD) / core.srOf(CCY);
        if (oR <= 18e18) {
            assertGe(prPost + 1e6, oR, "strengthening never lands below the oracle");
        } else {
            assertLe(prPost, oR + 1e6, "devaluation never lands above the oracle");
        }
    }

    /// @dev Cor. 2 for every size, not just the boundary: any trade at or past
    /// Delta^eq lands P_R' = O_R (the remainder is rate-preserving at par). On
    /// the strengthening side the purse is bounded ample so the crossing, not
    /// the wall, is the split.
    function test_fuzz_expansion_crossingLandsOnOracle(uint256 dU, uint256 oR, uint256 cU) public {
        dU = bound(dU, 100e18, 1_000_000e18); // >= Delta^eq = S_R
        oR = bound(oR, 1e18, 100e18);
        uint256 lambda = (18e18 * WAD) / oR;
        if (lambda > WAD) {
            uint256 bill = (SR * (lambda - WAD)) / WAD + 1;
            cU = bound(cU, bill + SR / 1e9 + 1, bill + 1000e18); // ample: cap >= Delta^eq
        } else {
            cU = bound(cU, 0, 1000e18);
        }
        _seed(oR, cU, 0, 0);

        core.expand(CCY, dU);

        uint256 prPost = (core.sfOf(CCY) * WAD) / core.srOf(CCY);
        assertApproxEqRel(prPost, oR, 1e12, "the crossing pins P_R' to O_R");
    }

    /// @dev A drained pool under a sub-parity rate floors both legs, so a dust
    /// entry would book the caller's dollar into escrow and mint nothing. The
    /// row refuses rather than keep it; zero in for zero out stays a no-op.
    function test_expansion_revertsWhenTheEntryMintsNothing() public {
        // oR below par, no pool to swap the minted R against.
        core.seedExpansionState(CCY, SR, SF, 0, 0, 0.79e18, 5e18, 0, 0);

        vm.expectRevert(Errors.VARQ__ZeroOutput.selector);
        core.expand(CCY, 1);

        // One wei above the boundary the fiat leg rounds to a whole unit.
        assertGt(core.expand(CCY, 2), 0, "the smallest accepted entry still mints");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                the differential ( mpmath )                 */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Cross-checks the whole issuance surface against a 60-digit
    /// reference that computes the GENERAL Delta^eq quotient (Cor. 2), so the
    /// n = 1 collapse the contract binds (Delta^eq = S_R) is itself under
    /// test. Directional: the contract never out-mints the real blend, and the
    /// shortfall stays within the derived floor budget - pR floors into lambda
    /// (error < 1 + WAD/oR lambda-wei), the single lambda-leg product floors
    /// once (< 1 + m/WAD + m/oR R-wei, m = min(dU, S_R) since no leg exceeds
    /// the split <= S_R), and the cap floor moves at most one input-wei
    /// between legs; the constant pads the branch-boundary flip.
    /// forge-config: default.fuzz.runs = 64
    /// forge-config: pr.fuzz.runs = 128
    /// forge-config: ci.fuzz.runs = 256
    function test_fuzz_expansion_differentialCrossingSplit(uint256 sR, uint256 pR, uint256 oR, uint256 cU, uint256 dU)
        public
    {
        sR = bound(sR, 1e18, 1e27);
        pR = bound(pR, 1e16, 1e20);
        oR = bound(oR, pR / 2, pR * 2); // lambda in [0.5, 2]
        cU = bound(cU, 0, 1e27);
        // Above the dust boundary: at the domain's weakest rate the fiat leg
        // floors to nothing below ~200 wei, which `VARQ__ZeroOutput` now
        // rejects. The boundary itself is pinned by a unit test rather than
        // explored here, since this fuzz measures the crossing split.
        dU = bound(dU, 1e3, 1e27);
        uint256 sF = (sR * pR) / WAD; // the script receives the actual sF
        core.seedExpansionState(CCY, sR, sF, sR, sF / 2, oR, cU, 0, 0);

        string[] memory cmd = new string[](7);
        cmd[0] = "python3";
        cmd[1] = "test/differential/crossing_split.py";
        cmd[2] = vm.toString(sF);
        cmd[3] = vm.toString(sR);
        cmd[4] = vm.toString(oR);
        cmd[5] = vm.toString(cU);
        cmd[6] = vm.toString(dU);
        uint256 ref = abi.decode(vm.ffi(cmd), (uint256));

        core.expand(CCY, dU);
        uint256 sol = core.srOf(CCY) - sR;

        uint256 m = dU < sR ? dU : sR;
        uint256 tol = 6 + 2 * (m / 1e18 + m / oR);
        assertLe(sol, ref, "minted past the high-precision blend");
        assertLe(ref - sol, tol, "over-conservative beyond the chain tolerance");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                            gas                             */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_expansion_gas() public {
        _seed(OR_EQ, 5e18, 20, 6000);
        core.expand(CCY, 1000e18);
        vm.snapshotGasLastCall("expansion (base case, no split)");
    }

    function test_expansion_crossingSplit_gas() public {
        _seed(17.5e18, 5e18, 20, 6000);
        core.expand(CCY, 150e18); // past Delta^eq: two legs, purse touched
        vm.snapshotGasLastCall("expansion (crossing split, two legs)");
    }
}
