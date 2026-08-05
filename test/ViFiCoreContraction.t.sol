// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {Errors} from "src/utils/Errors.sol";
import {ContractionHarness} from "test/utils/ContractionHarness.sol";

/// @notice The CM 5.2 exit row: the optimal split, the reverse swap, the
/// exercise at par, and the terminal skim.
/// @dev Measures the library member against the maths, not the settlement
/// wrapper: the exit fiat is passed directly and the USD owed comes back as a
/// return value, because the delta pair and the native down-scale belong to
/// the core entrypoint that lands with the second half of #35.
contract ViFiCoreContractionTest is Test {
    ContractionHarness internal core;

    bytes32 internal constant CCY = bytes32((uint256(1) << 160) | uint256(0xc0ffee));
    uint256 internal constant WAD = 1e18;

    /// @dev CM's reference VFE (Example 1), 18d: P_R = S_F/S_R = 18 and the
    /// pool sits at rho = Y_F/X_R = 10, with 500 of circulating fiat.
    uint256 internal constant SR = 100e18;
    uint256 internal constant SF = 1800e18;
    uint256 internal constant XR = 100e18;
    uint256 internal constant YF = 1000e18;
    uint256 internal constant WF = 500e18;
    uint256 internal constant CU = 5e18;

    function setUp() public {
        core = new ContractionHarness();
    }

    function _seed(uint256 gammaBps, uint256 alphaBps) internal {
        core.seedContractionState(CCY, SR, SF, XR, YF, WF, CU, gammaBps, alphaBps);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                   the worked CM example                    */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev CM Example 3, the fixture that closes in exact arithmetic: exiting
    /// the entire circulating supply of 500 obtains x(500) = 600/36 = 16.67 R,
    /// the quantity CM meets again as Delta^max_R.
    function test_contraction_reproducesTheWorkedExample() public {
        _seed(0, 0);

        uint256 root = core.rootFor(CCY, WF);

        assertEq(root, (600e18 * WAD) / 36e18, "x(500) = (3300 - 2700) / 36");
        assertApproxEqAbs(root, 16.666666666666666666e18, 1, "16.67 R, as printed");
    }

    /// @dev The refund vanishes at the optimum (CM Def. 7): the two legs the
    /// split pays for consume the exit down to flooring dust, which is what
    /// makes the split optimal rather than merely feasible.
    function test_contraction_theOptimumConsumesTheWholeExit() public {
        _seed(0, 0);
        uint256 zfBefore = core.zfOf(CCY);

        core.contract_(CCY, WF);

        assertLt(core.zfOf(CCY) - zfBefore, 100, "the residual is dust, not a refund");
    }

    /// @dev The pool leg buys R and the exercise leg redeems it at par, so the
    /// caller receives the root itself when no fee is charged (Def. 3).
    function test_contraction_redeemsAtNominalPar() public {
        _seed(0, 0);
        uint256 root = core.rootFor(CCY, WF);

        uint256 outU = core.contract_(CCY, WF);

        assertEq(outU, root, "R exercises one for one with USD");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    the conservation row                    */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev CM Prop. 4: the row is (-D_U, -D_U, +alpha D_U gamma, +beta D_U
    /// gamma, 0 | 0, -D_U(1-gamma)). Every entry, at a fee that splits.
    function test_contraction_matchesTheConservationRow() public {
        _seed(30, 6000); // 0.30% fee, 60% of it to alpha
        uint256 root = core.rootFor(CCY, WF);
        uint256 fee = (root * 30 + 9_999) / 10_000;

        uint256 outU = core.contract_(CCY, WF);

        assertEq(core.suOf(CCY), SR + CU - root, "S_U falls by the redemption");
        assertEq(core.srOf(CCY), SR - root, "S_R falls by the same");
        assertEq(core.quOf(CCY), (fee * 6000) / 10_000, "alpha share to Q_U");
        assertEq(core.buOf(CCY), fee - (fee * 6000) / 10_000, "beta share to B_U");
        assertEq(core.euOf(CCY), SR + CU - outU, "escrow falls by the net out only");
        assertEq(outU, root - fee, "the skim is terminal, on the USD leg");
    }

    /// @dev I1 restated as the row's own identity: what left the escrow equals
    /// what left supply less what the buckets kept.
    function test_contraction_conservesEscrow() public {
        _seed(30, 6000);

        core.contract_(CCY, WF);

        assertEq(core.euOf(CCY), core.suOf(CCY) + core.quOf(CCY) + core.buOf(CCY), "I1 holds post-contraction");
    }

    /// @dev I3: the redeemed R leaves the pool, so supply and location fall
    /// together and the parked book is untouched.
    function test_contraction_conservesRedemptionLocation() public {
        _seed(0, 0);

        core.contract_(CCY, WF);

        assertEq(core.srOf(CCY), core.xrOf(CCY), "S_R = X_R + Z_R with an empty parked book");
    }

    /// @dev The buffer is untouched, which is the row's `Delta C_U = 0` and the
    /// reason an exit moves no funding state.
    function test_contraction_leavesTheBufferUntouched() public {
        _seed(0, 0);

        core.contract_(CCY, WF);

        assertEq(core.suOf(CCY) - core.srOf(CCY), CU, "C_U is unchanged by the exit");
    }

    /// @dev Only the exercised fiat leaves supply, never the whole exit: the
    /// swap leg moves fiat into the pool rather than retiring it. This is the
    /// A.1 erratum, and asserting it is what keeps the double-count out.
    function test_contraction_retiresOnlyTheExercisedFiat() public {
        _seed(0, 0);
        uint256 root = core.rootFor(CCY, WF);
        uint256 exercised = (root * ((SF * WAD) / SR)) / WAD;

        core.contract_(CCY, WF);

        assertEq(core.sfOf(CCY), SF - exercised, "S_F falls by the exercise leg alone");
    }

    /// @dev Holdings do not unbook here: `wF` moves at settle time, when the
    /// caller's vFiat debt clears through `burn` (spec 5.1). The gap the exit
    /// leaves in I2 is exactly what that burn will remove.
    function test_contraction_deferredFiatGapEqualsTheExit() public {
        _seed(0, 0);

        core.contract_(CCY, WF);

        uint256 fiatSum = core.wFOf(CCY) + core.yfOf(CCY) + core.zfOf(CCY);
        assertEq(fiatSum, core.sfOf(CCY) + WF, "the I2 gap is exactly the exit the burn retires");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    the standing properties                 */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev CM Prop. 5, the property the whole design turns on: whoever leaves,
    /// the rate the remaining holders sit at is untouched. Exact in real
    /// arithmetic; integer flooring leaves at most a wei of drift.
    function test_fuzz_contraction_isRateNeutral(uint256 exitF) public {
        exitF = bound(exitF, 29, WF); // the smallest exit the row prices
        _seed(0, 0);
        uint256 rateBefore = (SF * WAD) / SR;

        core.contract_(CCY, exitF);

        uint256 rateAfter = (core.sfOf(CCY) * WAD) / core.srOf(CCY);
        assertApproxEqAbs(rateAfter, rateBefore, 1e3, "P_R survives the exit");
    }

    /// @dev The residual is what flooring left behind, never the commitment
    /// itself. The row rejects any exit whose legs both floor to nothing, so an
    /// accepted exit has always consumed something and the strict bound holds by
    /// construction. `>= 0` is what a uint can only ever satisfy; this upper
    /// bound is what separates a flooring residual from an exit swept whole.
    function test_fuzz_contraction_dustIsStrictlyBelowTheCommitment(uint256 exitF) public {
        exitF = bound(exitF, 29, WF); // the smallest exit the row prices
        _seed(0, 0);
        uint256 zfBefore = core.zfOf(CCY);

        core.contract_(CCY, exitF);

        assertLt(core.zfOf(CCY) - zfBefore, exitF, "the exit consumed nothing");
    }

    /// @dev The exit never over-pays: what the caller receives is bounded by
    /// the R the split obtained, and the fee only reduces it further.
    function test_fuzz_contraction_neverOverPays(uint256 exitF, uint256 gammaBps) public {
        exitF = bound(exitF, 29, WF); // the smallest exit the row prices
        // Well past any rate governance would set, but short of the ceiling
        // where the fee consumes the payout outright: that case turns on the
        // registration-time gamma bound, which is #36's to settle.
        gammaBps = bound(gammaBps, 0, 2_000);
        _seed(gammaBps, 5000);
        uint256 root = core.rootFor(CCY, exitF);

        uint256 outU = core.contract_(CCY, exitF);

        assertLe(outU, root, "never more than the redeemed par");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                        the guards                          */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev CM Lemma 2 promises a strictly positive root for any positive exit;
    /// integer flooring breaks that below the smallest exit buying a whole wei
    /// of R. Sweeping there would take the whole commitment and pay nothing, so
    /// the row refuses instead of applying the G-29 dust rule out of its domain.
    function test_contraction_revertsBelowTheSmallestPricedExit() public {
        _seed(0, 0);

        // P_R = 18 here, and the first exit buying a whole wei of R is 29.
        assertEq(core.rootFor(CCY, 28), 0, "the root still floors to nothing");
        vm.expectRevert(Errors.VARQ__ZeroOutput.selector);
        core.contract_(CCY, 28);

        assertGt(core.rootFor(CCY, 29), 0, "the first priced exit has a root");
        assertGt(core.contract_(CCY, 29), 0, "and it pays");
    }

    /// @dev A root of one is not enough on its own. Under a sub-parity P_R both
    /// legs can still floor to nothing, and the sweep would take the whole
    /// commitment for a payout of one wei. The guard is on what the exit
    /// consumed, so this reaches the same revert as a zero root.
    function test_contraction_revertsWhenBothLegsFloorAtAUnitRoot() public {
        // P_R = 0.79, a rate a currency worth more than a dollar really carries.
        core.seedContractionState(CCY, 100e18, 79e18, 100e18, 40e18, 39e18, CU, 0, 0);

        assertEq(core.rootFor(CCY, 2), 1, "the root itself is non-zero");
        vm.expectRevert(Errors.VARQ__ZeroOutput.selector);
        core.contract_(CCY, 2);
    }

    /// @dev All R resting in `zR` is a state I3 permits, and no exit can price
    /// against an empty pool. The root floors to zero, which is the same
    /// condition as a dust exit and takes the same named revert.
    function test_contraction_revertsWithoutAPool() public {
        core.seedContractionState(CCY, SR, SF, 0, 0, WF, CU, 0, 0);

        vm.expectRevert(Errors.VARQ__ZeroOutput.selector);
        core.contract_(CCY, 1e18);
    }

    /// @dev P_R prices the exercise leg and scales the root. At zero the
    /// quadratic is undefined, exactly as the oracle rate is for an entry, and
    /// it reuses that same error.
    function test_contraction_revertsWithoutARate() public {
        core.seedContractionState(CCY, SR, 0, XR, 0, 0, CU, 0, 0);

        vm.expectRevert(Errors.VARQ__NoRate.selector);
        core.contract_(CCY, 1e18);
    }

    /// @dev An empty redemption supply has nothing to redeem against and no
    /// P_R to price the exercise leg at.
    function test_contraction_revertsWithoutRedemptionSupply() public {
        core.seedContractionState(CCY, 0, 0, 0, 0, 0, 0, 0, 0);

        vm.expectRevert(Errors.VARQ__NoRedemption.selector);
        core.contract_(CCY, 1e18);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                            gas                             */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The whole-supply exit: the pool leg drains to nothing, so the
    /// exercise leg carries the row and the residual sweep runs.
    function test_contraction_gas() public {
        _seed(20, 6000);
        core.contract_(CCY, WF);
        vm.snapshotGasLastCall("contraction (whole circulating supply)");
    }

    /// @dev The common case: a partial exit the pool absorbs on its own.
    function test_contraction_partial_gas() public {
        _seed(20, 6000);
        core.contract_(CCY, WF / 10);
        vm.snapshotGasLastCall("contraction (partial, pool absorbs)");
    }
}
