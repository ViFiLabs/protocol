// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {ExpansionHarness} from "test/utils/ExpansionHarness.sol";
import {Dollars, Fiat} from "src/utils/Money.sol";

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
        assertEq(core.wFOf(CCY), outF, "holdings booked to the caller");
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
    /*              the budget split ( CM Def. 6, I2 )            */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The cap: subsidized issuance never spends past C_U. A trade larger
    /// than C_U/(lambda-1) executes in two legs and lands the buffer at zero.
    /// @dev CM says "exactly zero" in exact arithmetic; under integer math the
    /// two floors (the cap, then the R mint) leave a wei or two unspent. The
    /// residue sits protocol-side, which is the correct direction: rounding it
    /// away would mint more R and spend buffer the trade had not earned.
    function test_expansion_budgetSplitLandsBufferAtZero() public {
        uint256 oR = 17.5e18;
        uint256 cU = 1e18; // bill for full convergence is 2.857: the cap binds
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

    /// @dev The one-sidedness of I2: a devaluation grows the buffer, so no cap
    /// applies however large the trade.
    function test_expansion_devaluationNeverSplits() public {
        uint256 oR = 20e18;
        _seed(oR, 0, 0, 0); // zero buffer, yet no split applies
        uint256 lambda = (18e18 * WAD) / oR;
        uint256 dU = 10_000e18;

        core.expand(CCY, dU);

        assertEq(core.srOf(CCY), SR + (dU * lambda) / WAD, "one leg at lambda throughout");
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

    /// @dev I2 in the fiat family: S_F = W_F + Y_F + Z_F holds across the
    /// mint-and-swap, which is what makes the swap leg a move rather than an
    /// issuance.
    function test_fuzz_expansion_conservesFiatSupply(uint256 grossIn) public {
        grossIn = bound(grossIn, 1e12, 100_000e18);
        _seed(OR_EQ, 5e18, 20, 6000);

        core.expand(CCY, grossIn);

        assertEq(core.sfOf(CCY), core.wFOf(CCY) + core.yfOf(CCY) + core.zfOf(CCY), "I2 holds post-expansion");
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

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                            gas                             */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_expansion_gas() public {
        _seed(OR_EQ, 5e18, 20, 6000);
        core.expand(CCY, 1000e18);
        vm.snapshotGasLastCall("expansion (base case, no split)");
    }
}
