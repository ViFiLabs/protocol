// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {VARQ} from "src/libraries/VARQ.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";
import {Dollars} from "src/utils/Money.sol";
import {AirlockHarness} from "test/utils/AirlockHarness.sol";
import {CoreStateDiff} from "test/utils/CoreStateDiff.sol";
import {OversizedAdapter, RevertingAdapter, SettableAdapter} from "test/utils/AYCMocks.sol";

/// @notice P8, the de-risk passage: pulling deployed depth back to the hub.
/// @dev CM's reference VFE throughout, so the worked numbers in section 5.3 are
/// checkable against these by hand.
contract AirlockTest is Test {
    bytes32 internal constant CCY = bytes32((uint256(1) << 160) | uint256(0xc0ffee));
    uint256 internal constant WAD = 1e18;

    // The reference VFE: P_R = S_F/S_R = 18, pool at rho = 10.
    uint256 internal constant SR = 100e18;
    uint256 internal constant SF = 1800e18;
    uint256 internal constant XR = 100e18;
    uint256 internal constant YF = 1000e18;
    uint256 internal constant WF = 500e18;
    uint256 internal constant CU = 5e18;

    AirlockHarness internal core;

    function setUp() public {
        core = new AirlockHarness(address(1), address(2));
    }

    /// @dev Parked books stocked. The pool legs are DERIVED so I2 and I3 hold
    /// on entry - `sR == xR + zR` and `sF == wF + yF + zF` - since a fixture
    /// that breaks them is not a state the protocol can reach, and every
    /// assertion below would be measuring a fiction.
    function _seedWithParked(uint256 zR, uint256 zF) internal {
        core.seedVfe(CCY, SR, SF, SR - zR, SF - WF - zF, zR, zF, WF, CU);
    }

    /// @dev Nothing parked, so any pull must reach the pool.
    function _seedPoolOnly() internal {
        core.seedVfe(CCY, SR, SF, SR, SF - WF - (SF - WF - YF), 0, SF - WF - YF, WF, CU);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                          the row                           */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The escrow row term by term: `(-r, -r, 0, 0, +r | 0, 0)`.
    function test_depthToHub_booksTheP8Row() public {
        _seedWithParked(10e18, 300e18);
        uint256 r = 5e18;
        (uint256 sU0, uint256 sR0,,,,,, uint256 hU0, uint256 eU0) = core.row(CCY);

        assertEq(core.pull(CCY, r), r, "exact fill reported the wrong execution");

        (uint256 sU1, uint256 sR1,,,,,, uint256 hU1, uint256 eU1) = core.row(CCY);
        assertEq(sU0 - sU1, r, "S_U did not fall by r");
        assertEq(sR0 - sR1, r, "S_R did not fall by r");
        assertEq(hU1 - hU0, r, "H_U did not rise by r");
        assertEq(eU1, eU0, "E_U moved - the passage is a reclassification");
    }

    /// @dev C_U = S_U - S_R, and both fall by r, so the buffer is untouched.
    /// CM calls the passage C_U-neutral; this is that, arithmetically.
    function test_depthToHub_leavesTheBufferUntouched() public {
        _seedWithParked(10e18, 300e18);
        (uint256 sU0, uint256 sR0,,,,,,,) = core.row(CCY);

        core.pull(CCY, 5e18);

        (uint256 sU1, uint256 sR1,,,,,,,) = core.row(CCY);
        assertEq(sU1 - sR1, sU0 - sR0, "C_U drifted");
    }

    /// @dev P_R = S_F/S_R must not move: exercising R consumes commensurate
    /// fiat precisely so the rate holds. A burn without it would reprice the
    /// VFE, which CM says is a different instrument entirely.
    function test_depthToHub_isRateNeutral() public {
        _seedWithParked(10e18, 300e18);
        (, uint256 sR0, uint256 sF0,,,,,,) = core.row(CCY);

        core.pull(CCY, 5e18);

        (, uint256 sR1, uint256 sF1,,,,,,) = core.row(CCY);
        assertEq((sF1 * WAD) / sR1, (sF0 * WAD) / sR0, "P_R moved");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    the routing discipline                  */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The parked layer sits one step from USD, so it drains first and the
    /// pool is untouched while it can cover the pull.
    function test_depthToHub_drainsParkedBeforeThePool() public {
        _seedWithParked(10e18, 300e18);
        (,,, uint256 xR0, uint256 yF0,,,,) = core.row(CCY);

        core.pull(CCY, 5e18);

        (,,, uint256 xR1, uint256 yF1, uint256 zR1,,,) = core.row(CCY);
        assertEq(xR1, xR0, "the pool gave up R while parked R remained");
        assertEq(yF1, yF0, "the pool gave up fiat while parked R remained");
        assertEq(zR1, 5e18, "the parked layer did not drain");
    }

    /// @dev Once parked R is exhausted the pool contributes a balanced slice,
    /// which preserves rho and therefore every mark that reads it.
    function test_depthToHub_poolSliceIsBalanced() public {
        _seedPoolOnly();
        (,,, uint256 xR0, uint256 yF0,,,,) = core.row(CCY);
        uint256 rho0 = (yF0 * WAD) / xR0;

        core.pull(CCY, 5e18);

        (,,, uint256 xR1, uint256 yF1,,,,) = core.row(CCY);
        assertLt(xR1, xR0, "the pool was not touched");
        assertApproxEqAbs((yF1 * WAD) / xR1, rho0, 1, "the slice was not balanced");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                        the guards                          */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The removal bound, read on the POOL. CM is explicit that the
    /// re-basing onto X_R is the seniority protection: on S_R the allowance
    /// would inflate by exactly Z_R and let a pull drain below the reserve.
    function test_depthToHub_partialFillsAtTheLiveCeiling() public {
        _seedPoolOnly();
        uint256 pR = (SF * WAD) / SR;
        uint256 removable = XR - VARQ.optimalR(XR, YF, pR, WF);
        (, uint256 sR0,,,,,,,) = core.row(CCY);

        uint256 executed = core.pull(CCY, removable + 1);

        (, uint256 sR1,,,,,,,) = core.row(CCY);
        assertEq(executed, 37.5e18, "wrong live ceiling");
        assertEq(sR0 - sR1, executed, "row did not use the partial fill");
    }

    /// @dev The removal bound is not what binds in practice, and that is worth
    /// pinning rather than discovering. Exercising `r` R needs `r P_R` fiat
    /// while a balanced pull brings only `r rho`, so each unit drains `Z_F` by
    /// `P_R - rho` - eight, at the reference VFE where `P_R = 18` and
    /// `rho = 10`. The effective limit is therefore `Z_F / (P_R - rho)`, and it
    /// sits well below `S^res_R`: a pull sized to the bound reverts on fiat,
    /// not on the bound. CM's `S^res_R` is a ceiling, not the constraint.
    function test_depthToHub_referenceVector_budgetBindsBeforeTheRemovalBound() public {
        _seedPoolOnly();
        uint256 pR = (SF * WAD) / SR;
        uint256 removable = XR - VARQ.optimalR(XR, YF, pR, WF);

        assertApproxEqAbs(XR - removable, 16.67e18, 0.01e18, "CM Example 4 optimal exit");
        assertApproxEqAbs(removable, 83.33e18, 0.01e18, "CM Example 4 removal ceiling");
        assertEq(core.pull(CCY, removable), 37.5e18, "fiat budget did not bind at 37.5");
    }

    /// @dev No naked burn: R leaves only with its fiat. Without enough parked
    /// fiat the exercise cannot happen, and reverting is the point - proceeding
    /// would raise P_R and reprice the VFE.
    function test_depthToHub_revertsWhenNothingIsRemovable() public {
        _seedWithParked(10e18, 0);

        vm.expectRevert(abi.encodeWithSelector(Errors.AIRLOCK__NothingRemovable.selector, CCY));
        core.pull(CCY, 5e18);
    }

    /// @dev A request of nothing and a ceiling of nothing are different states
    /// and now report differently. The gauge answers zero for both, so the
    /// passage used to tell a currency holding 300e18 parked that it had
    /// nothing to remove.
    function test_depthToHub_revertsOnZero() public {
        _seedWithParked(10e18, 300e18);

        vm.expectRevert(Errors.AIRLOCK__ZeroAmount.selector);
        core.pull(CCY, 0);
    }

    /// @dev The ceiling arm, which had no fixture of its own, and the reason a
    /// `P_R > rho` one cannot exist. I2 and I3 make the two limits dependent:
    /// substituting `S_F = W_F + Y_F + Z_F` and `S_R = X_R + Z_R` collapses the
    /// fiat budget `(Z_F - rho Z_R)/(P_R - rho)` to `S_R - W_F/(P_R - rho)`,
    /// against a removal ceiling of `Z_R + (X_R - x(W_F)) = S_R - x(W_F)`. The
    /// exit root is concave in `W_F` and starts at slope `1/(P_R + rho)`, which
    /// is below `1/(P_R - rho)`, so `x(W_F) < W_F/(P_R - rho)` for every
    /// `W_F > 0`: the budget is STRICTLY tighter whenever any fiat circulates.
    /// The ceiling therefore binds only as a tie, at `W_F = 0`, and this is
    /// that state.
    function test_depthToHub_theRemovalCeilingBindsOnlyWithNoCirculatingFiat() public {
        // P_R = rho = 5, W_F = 0: the whole pool is removable, and the ceiling
        // reaches the whole supply.
        core.seedVfe(CCY, 120e18, 600e18, 100e18, 500e18, 20e18, 100e18, 0, CU);
        assertEq(VARQ.optimalR(100e18, 500e18, 5e18, 0), 0, "no circulating fiat, so no reserve to keep");
        assertEq(core.raisableOf(CCY), 120e18, "the ceiling did not admit the whole supply");
        assertEq(core.pull(CCY, type(uint256).max), 120e18, "the pull was not held at the ceiling");

        // One wei of circulating fiat, and the budget is tighter than the
        // ceiling again, which is the general case.
        core.seedVfe(CCY, 120e18, 600e18, 100e18, 500e18, 20e18, 100e18 - 1, 1, CU);
        assertLt(core.raisableOf(CCY), 120e18, "circulating fiat did not tighten the limit");
    }

    /// @dev An empty pool is a live resting state, and P8 itself is one of the
    /// ways to reach it: a currency with no circulating fiat keeps no
    /// `W_F`-service reserve, so a pull takes `X_R` flat and the next P7 parks
    /// its whole mint against the drained pool (CM 5.3). The gauge used to
    /// short-circuit `X_R == 0` to zero, which stranded that capital: the pull
    /// reverted `NothingRemovable`, and the impairment ladder read a zero cap
    /// and refused a loss the parked books could have covered.
    function test_depthToHub_anEmptyPoolStillPullsItsParkedBooksBack() public {
        // Everything parked, no pool at all, and no circulating fiat to serve.
        core.seedVfe(CCY, SR, SF, 0, 0, SR, SF, 0, CU);

        assertEq(core.raisableOf(CCY), 100e18, "the parked books quoted no capacity");

        uint256 executed = core.pull(CCY, 40e18);
        assertEq(executed, 40e18, "the parked-only pull did not execute");

        (,,, uint256 xR,, uint256 zR,,,) = core.row(CCY);
        assertEq(xR, 0, "the pull opened a pool");
        assertEq(zR, 60e18, "the parked book did not drain by the pull");
    }

    /// @dev A request below the quote must fill, not revert. Once the pool is
    /// sliced, drawability is not monotone: the slice floors while the exercise
    /// leg ceils, so a few single-wei amounts under an accepted quote cannot be
    /// drawn. Capping outside the gauge handed one of those to the effects,
    /// which refused it with `InsufficientParkedFiat` rather than partial
    /// filling. The state below is the I2/I3-exact counterexample.
    function test_depthToHub_everySubQuoteRequestFillsRatherThanReverts() public {
        uint256 sR = 2_000_000_000_000_000_002;
        uint256 sF = 1_000_000_000_000_000_003;
        uint256 xR = 1_448_608_031_268_702_206;
        uint256 zR = 551_391_968_731_297_796;
        uint256 zF = 291_561_199_646_889_093;
        uint256 wF = 84_332_183_317_182_584;
        uint256 yF = sF - wF - zF;

        core.seedVfe(CCY, sR, sF, xR, yF, zR, zF, wF, CU);
        uint256 quote = core.raisableOf(CCY);
        assertEq(quote, 780_763_974_349_148_828, "the counterexample state moved");

        for (uint256 back = 0; back <= 10; back++) {
            uint256 request = quote - back;
            core.seedVfe(CCY, sR, sF, xR, yF, zR, zF, wF, CU);

            uint256 executed = core.pull(CCY, request);
            assertLe(executed, request, "the pull exceeded the request");
            // At most the one-wei hole the floor/ceil interplay can dig. Never
            // a revert, and never a silent zero.
            assertGe(executed, request - 1, "the walk stepped past more than a hole");
        }
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                        properties                          */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The row holds at any size the bound admits: E_U still, C_U still,
    /// H_U up by exactly what S_U gave.
    function test_fuzz_depthToHub_rowHoldsAtAnySize(uint256 r) public {
        _seedWithParked(10e18, 300e18);
        // Bounded by what the parked fiat can actually fund, not by the
        // removal bound, per the test above.
        r = bound(r, 1e15, 5e18);

        (uint256 sU0, uint256 sR0,,,,,, uint256 hU0, uint256 eU0) = core.row(CCY);
        core.pull(CCY, r);
        (uint256 sU1, uint256 sR1,,,,,, uint256 hU1, uint256 eU1) = core.row(CCY);

        assertEq(eU1, eU0, "E_U moved");
        assertEq(sU1 - sR1, sU0 - sR0, "C_U drifted");
        assertEq(hU1 - hU0, sU0 - sU1, "the hub gained something the VFE did not give");
    }

    function test_depthToHub_gas() public {
        _seedWithParked(10e18, 300e18);
        core.pull(CCY, 5e18);
        vm.snapshotGasLastCall("Airlock.depthToHub (parked covers it)");
    }
}

/// @notice P6/P7 and the two global-float edges, each through the dispatcher.
contract AirlockPassagesTest is Test {
    bytes32 internal constant CCY = bytes32((uint256(1) << 160) | uint256(0xc0ffee));
    uint256 internal constant WAD = 1e18;
    uint256 internal constant SR = 100e18;
    uint256 internal constant SF = 1800e18;
    uint256 internal constant XR = 100e18;
    uint256 internal constant YF = 1000e18;
    uint256 internal constant WF = 500e18;
    uint256 internal constant ZF = 300e18;

    AirlockHarness internal core;

    function setUp() public {
        core = new AirlockHarness(address(1), address(2));
    }

    function _seedReference(uint256 cU, uint256 hub, uint256 oR) internal {
        core.seedVfe(CCY, SR, SF, XR, YF, 0, ZF, WF, cU);
        core.seedBuckets(CCY, hub, 0, 0);
        core.seedOracle(CCY, oR, uint64(block.timestamp), 30 days);
    }

    function test_floatToHub_booksTheFloatRow() public {
        _seedReference(5e18, 0, 18e18);
        core.seedFloat(10e18);
        (,,,,,,, uint256 hU0, uint256 eU0) = core.row(CCY);

        assertEq(core.move(DataTypes.Passage.FloatToHub, CCY, 4e18), 4e18);

        (,,,,,,, uint256 hU1, uint256 eU1) = core.row(CCY);
        assertEq(core.floatOf(), 6e18, "float row");
        assertEq(hU1 - hU0, 4e18, "hub row");
        assertEq(eU1 - eU0, 4e18, "escrow row");
        core.checkVfe(CCY);
    }

    function test_floatToHub_revertsOnInsufficientFloat() public {
        _seedReference(5e18, 0, 18e18);
        core.seedFloat(3e18);

        vm.expectRevert(abi.encodeWithSelector(Errors.AIRLOCK__InsufficientFloat.selector, 4e18, 3e18));
        core.move(DataTypes.Passage.FloatToHub, CCY, 4e18);
    }

    function test_hubToFloat_booksTheMirrorRow() public {
        _seedReference(5e18, 10e18, 18e18);
        (,,,,,,, uint256 hU0, uint256 eU0) = core.row(CCY);

        assertEq(core.move(DataTypes.Passage.HubToFloat, CCY, 4e18), 4e18);

        (,,,,,,, uint256 hU1, uint256 eU1) = core.row(CCY);
        assertEq(core.floatOf(), 4e18, "float row");
        assertEq(hU0 - hU1, 4e18, "hub row");
        assertEq(eU0 - eU1, 4e18, "escrow row");
        core.checkVfe(CCY);
    }

    function test_hubToFloat_revertsOnInsufficientHub() public {
        _seedReference(5e18, 3e18, 18e18);

        vm.expectRevert(abi.encodeWithSelector(Errors.AIRLOCK__InsufficientHub.selector, CCY, 4e18, 3e18));
        core.move(DataTypes.Passage.HubToFloat, CCY, 4e18);
    }

    function test_hubToHeadroom_booksTheP6Row() public {
        _seedReference(5e18, 10e18, 18e18);
        (uint256 sU0,,,,,,, uint256 hU0, uint256 eU0) = core.row(CCY);

        assertEq(core.move(DataTypes.Passage.HubToHeadroom, CCY, 4e18), 4e18);

        (uint256 sU1,,,,,,, uint256 hU1, uint256 eU1) = core.row(CCY);
        assertEq(sU1 - sU0, 4e18, "headroom row");
        assertEq(hU0 - hU1, 4e18, "hub row");
        assertEq(eU1, eU0, "escrow moved");
        core.checkVfe(CCY);
    }

    function test_hubToHeadroom_revertsOnInsufficientHub() public {
        _seedReference(5e18, 3e18, 18e18);

        vm.expectRevert(abi.encodeWithSelector(Errors.AIRLOCK__InsufficientHub.selector, CCY, 4e18, 3e18));
        core.move(DataTypes.Passage.HubToHeadroom, CCY, 4e18);
    }

    function test_reallocate_dispatcherRejectsZeroOnce() public {
        _seedReference(5e18, 10e18, 18e18);

        vm.expectRevert(Errors.AIRLOCK__ZeroAmount.selector);
        core.move(DataTypes.Passage.HubToHeadroom, CCY, 0);
    }

    function test_hubToDepth_mintsUnderLambdaBelowOne() public {
        _seedReference(20e18, 10e18, 20e18);
        (, uint256 sR0,,,,,,,) = core.row(CCY);

        core.move(DataTypes.Passage.HubToDepth, CCY, 2e18);

        (, uint256 sR1,,,,,,,) = core.row(CCY);
        assertEq(sR1 - sR0, 1.8e18, "lambda < 1 mint");
        core.checkVfe(CCY);
    }

    function test_hubToDepth_mintsAtLambdaOne() public {
        _seedReference(20e18, 10e18, 18e18);
        (, uint256 sR0,,,,,,,) = core.row(CCY);

        core.move(DataTypes.Passage.HubToDepth, CCY, 2e18);

        (, uint256 sR1,,,,,,,) = core.row(CCY);
        assertEq(sR1 - sR0, 2e18, "lambda == 1 mint");
        core.checkVfe(CCY);
    }

    function test_hubToDepth_mintsUnderLambdaAboveOne() public {
        _seedReference(20e18, 10e18, 10e18);
        (, uint256 sR0,,,,,,,) = core.row(CCY);

        core.move(DataTypes.Passage.HubToDepth, CCY, 2e18);

        (, uint256 sR1,,,,,,,) = core.row(CCY);
        assertEq(sR1 - sR0, 3.6e18, "lambda > 1 mint");
        core.checkVfe(CCY);
    }

    function test_hubToDepth_budgetWallPreservesI4() public {
        _seedReference(1e18, 10e18, 9e18);
        (, uint256 sR0,,,,,,,) = core.row(CCY);

        core.move(DataTypes.Passage.HubToDepth, CCY, 5e18);

        (uint256 sU1, uint256 sR1,,,,,,,) = core.row(CCY);
        assertEq(sR1 - sR0, 6e18, "budget split");
        assertEq(sU1, sR1, "budget wall spent past I4");
        core.checkVfe(CCY);
    }

    function test_hubToDepth_staleRateClampsIssuanceToPar() public {
        _seedReference(20e18, 10e18, 9e18);
        core.seedOracle(CCY, 9e18, uint64(block.timestamp), 1 days);
        vm.warp(block.timestamp + 1 days + 1);
        (, uint256 sR0,,,,,,,) = core.row(CCY);

        core.move(DataTypes.Passage.HubToDepth, CCY, 2e18);

        (, uint256 sR1,,,,,,,) = core.row(CCY);
        assertEq(sR1 - sR0, 2e18, "stale lambda was not clamped");
        core.checkVfe(CCY);
    }

    function test_hubToDepth_rBoundPushLeavesFiatResidueParked() public {
        _seedReference(20e18, 10e18, 18e18);

        core.move(DataTypes.Passage.HubToDepth, CCY, 1e18);

        (,,, uint256 xR, uint256 yF, uint256 zR, uint256 zF,,) = core.row(CCY);
        assertEq(xR, 101e18, "R-bound q");
        assertEq(yF, 1010e18, "balanced fiat push");
        assertEq(zR, 0, "R residue");
        assertEq(zF, 308e18, "fiat residue");
    }

    function test_hubToDepth_fiatBoundPushLeavesRResidueParked() public {
        _seedReference(1000e18, 10e18, 5e18);

        core.move(DataTypes.Passage.HubToDepth, CCY, 1e18);

        (,,, uint256 xR, uint256 yF, uint256 zR, uint256 zF,,) = core.row(CCY);
        assertEq(xR, 100.5e18, "fiat-bound q");
        assertEq(yF, 1005e18, "fiat-bound f");
        assertEq(zR, 3.1e18, "R residue");
        assertEq(zF, ZF, "pre-existing fiat was spent");
        core.checkVfe(CCY);
    }

    function test_hubToDepth_emptyPoolRestsTheWholeMintParked() public {
        core.seedVfe(CCY, SR, SF, 0, 0, SR, SF - WF, WF, 20e18);
        core.seedBuckets(CCY, 10e18, 0, 0);
        core.seedOracle(CCY, 18e18, uint64(block.timestamp), 30 days);
        core.register(CCY);
        uint256 nav0 = Dollars.unwrap(core.nav());

        core.move(DataTypes.Passage.HubToDepth, CCY, 1e18);

        (,,, uint256 xR, uint256 yF, uint256 zR, uint256 zF,,) = core.row(CCY);
        assertEq(xR, 0, "P7 opened R depth");
        assertEq(yF, 0, "P7 opened fiat depth");
        assertEq(zR, 101e18, "R mint did not park");
        assertEq(zF, 1318e18, "fiat mint did not park");
        assertEq(Dollars.unwrap(core.nav()), nav0, "fully parked P7 moved NAV");
        core.checkVfe(CCY);
    }

    function test_hubToDepth_revertsWithoutAnOracleRate() public {
        _seedReference(20e18, 10e18, 0);

        vm.expectRevert(Errors.VARQ__NoRate.selector);
        core.move(DataTypes.Passage.HubToDepth, CCY, 1e18);
    }

    function test_fuzz_hubToDepthThenDepthToHub_preservesRatesWithinFlooringBand(uint256 push, uint256 pull) public {
        push = bound(push, 1e12, 10e18);
        pull = bound(pull, 1e12, 20e18);
        _seedReference(100e18, 20e18, 18e18);
        (,, uint256 sF0, uint256 xR0, uint256 yF0,,,,) = core.row(CCY);
        uint256 pR0 = Math.mulDiv(sF0, WAD, SR);
        uint256 rho0 = Math.mulDiv(yF0, WAD, xR0);

        core.move(DataTypes.Passage.HubToDepth, CCY, push);
        core.move(DataTypes.Passage.DepthToHub, CCY, pull);

        (, uint256 sR1, uint256 sF1, uint256 xR1, uint256 yF1,,,,) = core.row(CCY);
        assertApproxEqAbs(Math.mulDiv(sF1, WAD, sR1), pR0, 2, "P_R flooring band");
        assertApproxEqAbs(Math.mulDiv(yF1, WAD, xR1), rho0, 2, "rho flooring band");
        core.checkVfe(CCY);
    }
}

/// @notice P5, the keeper vent from excess headroom into the hub.
/// @dev The row is a one-VFE escrow reclassification. The raw-storage diff
/// proves every field outside S_U and H_U is bit-still.
contract AirlockVentTest is Test {
    bytes32 internal constant CCY = bytes32((uint256(1) << 160) | uint256(0xc0ffee));
    uint256 internal constant WAD = 1e18;

    uint256 internal constant SR = 100e18;
    uint256 internal constant SF = 1800e18;
    uint256 internal constant XR = 100e18;
    uint256 internal constant YF = 1000e18;
    uint256 internal constant WF = 500e18;
    uint256 internal constant ZF = 300e18;

    AirlockHarness internal core;

    function setUp() public {
        core = new AirlockHarness(address(1), address(2));
    }

    function _seed(uint256 cU, uint256 rrMax) internal {
        core.seedVfe(CCY, SR, SF, XR, YF, 0, ZF, WF, cU);
        core.seedParams(CCY, rrMax);
    }

    function _assertFuzzVentRested(uint256 ceiling, uint256 nav0) internal {
        (uint256 sU, uint256 sR, uint256 sF, uint256 xR, uint256 yF,,,,) = core.row(CCY);
        assertEq(sU, ceiling, "did not rest at the ceiling");
        assertEq(Math.mulDiv(sF, WAD, sR), 18 * WAD, "P_R moved");
        assertEq(Math.mulDiv(yF, WAD, xR), 10 * WAD, "rho moved");
        assertEq(Dollars.unwrap(core.nav()), nav0, "NAV moved");
        core.checkVfe(CCY);

        vm.expectRevert(abi.encodeWithSelector(Errors.AIRLOCK__VentNotDue.selector, CCY, ceiling, ceiling));
        core.doVent(CCY);
    }

    function test_vent_revertsAtTheCeiling() public {
        _seed(5e18, 1.05e18);

        vm.expectRevert(abi.encodeWithSelector(Errors.AIRLOCK__VentNotDue.selector, CCY, 105e18, 105e18));
        core.doVent(CCY);
    }

    function test_vent_oneWeiAboveTheCeilingVentsOneWeiAndRestsAtTheCeiling() public {
        _seed(5e18 + 1, 1.05e18);
        CoreStateDiff.Snapshot memory before_ = CoreStateDiff.snapshot(vm, address(core), CCY);
        (uint256 sU0,,,,,,, uint256 hU0, uint256 eU0) = core.row(CCY);

        uint256 e = core.doVent(CCY);

        (uint256 sU1,,,,,,, uint256 hU1, uint256 eU1) = core.row(CCY);
        CoreStateDiff.Snapshot memory after_ = CoreStateDiff.snapshot(vm, address(core), CCY);
        assertEq(e, 1, "wrong excess");
        assertEq(sU0 - sU1, e, "S_U row");
        assertEq(hU1 - hU0, e, "H_U row");
        assertEq(eU1, eU0, "E_U moved");
        assertTrue(CoreStateDiff.onlyVentFieldsChanged(before_, after_), "P5 widened beyond S_U and H_U");

        vm.expectRevert(abi.encodeWithSelector(Errors.AIRLOCK__VentNotDue.selector, CCY, sU1, sU1));
        core.doVent(CCY);
    }

    function test_vent_revertsWhenRrMaxIsUnconfigured() public {
        _seed(5e18, 0);

        vm.expectRevert(abi.encodeWithSelector(Errors.AIRLOCK__VentCeilingBelowParity.selector, CCY, 0));
        core.doVent(CCY);
    }

    function test_vent_revertsWhenRrMaxIsBelowParity() public {
        _seed(5e18, WAD - 1);

        vm.expectRevert(abi.encodeWithSelector(Errors.AIRLOCK__VentCeilingBelowParity.selector, CCY, WAD - 1));
        core.doVent(CCY);
    }

    /// @dev The other side of the bracket. Without it `mulDiv` panics `0x11`
    /// and vent is bricked for the currency behind a bare arithmetic error, so
    /// a bad write from a future setter would be undiagnosable from the trace.
    function test_vent_revertsWhenRrMaxIsAboveRange() public {
        _seed(5e18, type(uint256).max);

        vm.expectRevert(
            abi.encodeWithSelector(Errors.AIRLOCK__VentCeilingAboveRange.selector, CCY, type(uint256).max, 1_000 * WAD)
        );
        core.doVent(CCY);
    }

    function test_vent_atParityDrainsTheWholeBuffer() public {
        _seed(5e18, WAD);
        core.checkVfe(CCY);

        assertEq(core.doVent(CCY), 5e18);

        (uint256 sU, uint256 sR,,,,,,,) = core.row(CCY);
        assertEq(sU, sR, "C_U did not rest at zero");
        core.checkVfe(CCY);
    }

    function test_vent_withZeroRedemptionSupplyVentsTheWholeBuffer() public {
        uint256 cU = 5e18;
        core.seedVfe(CCY, 0, 0, 0, 0, 0, 0, 0, cU);
        core.seedParams(CCY, 2 * WAD);
        core.checkVfe(CCY);

        assertEq(core.doVent(CCY), cU);

        (uint256 sU, uint256 sR,,,,,, uint256 hU, uint256 eU) = core.row(CCY);
        assertEq(sU, 0, "S_U did not rest at zero");
        assertEq(sR, 0, "S_R moved");
        assertEq(hU, cU, "hub did not receive the buffer");
        assertEq(eU, cU, "E_U moved");
        core.checkVfe(CCY);
    }

    /// @dev One ceiling and one floor drive both the test and the amount. The
    /// row preserves the standing identities, both rates, and booked NAV, then
    /// makes a second call fail at the exact rested ceiling.
    function test_fuzz_vent_preservesTheRowRatesAndNav(uint256 sR, uint256 rrMax, uint256 excess) public {
        sR = bound(sR, 1e12, 1_000_000e18);
        rrMax = bound(rrMax, WAD, 5 * WAD);
        excess = bound(excess, 1, 1_000_000e18);
        uint256 ceiling = Math.mulDiv(rrMax, sR, WAD);

        core.seedVfe(CCY, sR, 18 * sR, sR, 10 * sR, 0, 3 * sR, 5 * sR, ceiling - sR + excess);
        core.seedParams(CCY, rrMax);
        core.register(CCY);
        core.checkVfe(CCY);
        uint256 nav0 = Dollars.unwrap(core.nav());

        assertEq(core.doVent(CCY), excess, "one-ceiling amount");

        _assertFuzzVentRested(ceiling, nav0);
    }
}

/// @notice P5 against the P4- ladder: vent reorders which bucket absorbs a loss.
/// @dev `_absorb` walks `A_U -> H_U -> Q_U -> headroom`, and headroom sits last
/// on purpose - a collateral event degrades repricing capacity only as a final
/// resort. Vent converts last-absorbed headroom into first-absorbed `H_U`, so a
/// vent taken before a loss changes which claimants pay it. `E_U` and NAV_LP are
/// identical either way, so the close-assert cannot see the reordering and no
/// reverse passage exists until #51. This suite pins the difference with
/// concrete numbers rather than leaving it undocumented.
contract AirlockVentSeniorityTest is Test {
    bytes32 internal constant CCY = bytes32((uint256(1) << 160) | uint256(0xc0ffee));
    address internal constant GOVERNANCE = address(1);

    // CM's reference VFE, as the mark suite uses it.
    uint256 internal constant SR = 100e18;
    uint256 internal constant SF = 1800e18;
    uint256 internal constant XR = 100e18;
    uint256 internal constant YF = 1000e18;
    uint256 internal constant WF = 500e18;
    uint256 internal constant ZF = 300e18;
    uint256 internal constant CU = 5e18;
    uint256 internal constant HU = 3e18;
    uint256 internal constant QU = 2e18;
    uint256 internal constant BU = 1e18;
    uint256 internal constant FLOAT = 20e18;

    uint256 internal constant BOOKED = 133e6;
    // M_U is 131 (float 20 + E_U 111); a reading of 107 leaves a residual of 24,
    // which is deliberately short of the ladder's full bucket capacity so the
    // walk stops inside it and the ordering is observable.
    uint256 internal constant IMPAIRED = 107e6;
    // Ceiling 102 against S_U of 105: the vent is due for 3, exactly the H_U the
    // fixture already holds, which doubles the first rung.
    uint256 internal constant RR_MAX = 1.02e18;

    AirlockHarness internal core;
    SettableAdapter internal adapter;

    function setUp() public {
        core = new AirlockHarness(GOVERNANCE, address(2));
        adapter = new SettableAdapter(BOOKED);
        DataTypes.AdmissionParams memory p = DataTypes.AdmissionParams({
            exposureCap: 1_000_000e6, haircut: 0, trustBand: 1e18, staleness: 1 days, harvestCadence: 1 days, validAt: 0
        });
        vm.prank(GOVERNANCE);
        core.listAdapter(address(adapter), p);
        core.seedBooked(address(adapter), BOOKED * 1e12);

        core.seedVfe(CCY, SR, SF, XR, YF, 0, ZF, WF, CU);
        core.seedBuckets(CCY, HU, QU, BU);
        core.seedParams(CCY, RR_MAX);
        core.register(CCY);
        core.seedFloat(FLOAT);
    }

    /// @dev Custody is the adapter alone, so the treatise's numbers land
    /// unmodified.
    function _impair() internal {
        adapter.set(IMPAIRED);
        core.doMark(address(adapter), 0);
    }

    /// @dev Without a vent the residual of 24 spends the float, exhausts `H_U`,
    /// and takes 1 from the fee bucket. Repricing capacity is untouched.
    function test_ventThenLoss_baselineLadderStopsInTheFeeBucket() public {
        _impair();

        (uint256 sU,,,,,,, uint256 hU, uint256 eU) = core.row(CCY);
        (uint256 qU,) = core.bucketsOf(CCY);
        assertEq(core.floatOf(), 0, "float");
        assertEq(hU, 0, "H_U exhausted");
        assertEq(qU, 1e18, "fee bucket took the remainder");
        assertEq(sU - SR, CU, "repricing capacity untouched");
        assertEq(eU, 107e18, "E_U");
        core.checkVfe(CCY);
    }

    /// @dev The same loss after a vent stops one rung earlier: the 3 the vent
    /// moved into `H_U` absorbs what the fee bucket paid before, so `Q_U` comes
    /// out whole and repricing capacity is 3 lower - the vent, not the loss,
    /// spent it. Same `E_U`, so the checkpoint sees no difference.
    function test_ventThenLoss_redirectsTheWriteDownOffTheFeeBucket() public {
        assertEq(core.doVent(CCY), 3e18, "vent amount");

        _impair();

        (uint256 sU,,,,,,, uint256 hU, uint256 eU) = core.row(CCY);
        (uint256 qU,) = core.bucketsOf(CCY);
        assertEq(core.floatOf(), 0, "float");
        assertEq(hU, 2e18, "H_U carried the rung the fee bucket paid before");
        assertEq(qU, QU, "fee bucket untouched");
        assertEq(sU - SR, 2e18, "repricing capacity spent by the vent, not the loss");
        assertEq(eU, 107e18, "E_U identical to the unvented ladder");
        core.checkVfe(CCY);
    }
}

/// @notice P4 / P4-, the signed mark: both directions on one entry.
/// @dev CM's reference VFE and its Example 7 impairment throughout, so every
/// number below is checkable against the treatise by hand. The setup is that
/// example's exactly: `E_U = 111`, float `A_U = 20`, so `M_U = 131`, against a
/// custody value of `133` - two dollars of slack.
contract AirlockMarkTest is Test {
    bytes32 internal constant CCY = bytes32((uint256(1) << 160) | uint256(0xc0ffee));
    bytes32 internal constant CCY2 = bytes32((uint256(2) << 160) | uint256(0xdecaf));

    address internal constant GOVERNANCE = address(1);

    // The reference VFE (CM 1.2): P_R = 18, rho = 10, D = 28.
    uint256 internal constant SR = 100e18;
    uint256 internal constant SF = 1800e18;
    uint256 internal constant XR = 100e18;
    uint256 internal constant YF = 1000e18;
    uint256 internal constant WF = 500e18;
    uint256 internal constant ZF = 300e18;
    uint256 internal constant CU = 5e18;
    uint256 internal constant HU = 3e18;
    uint256 internal constant QU = 2e18;
    uint256 internal constant BU = 1e18;

    uint256 internal constant EU = SR + CU + HU + QU + BU; // 111
    uint256 internal constant FLOAT = 20e18;

    /// @dev The adapter's own unit. Custody is quoted 6d and the ledger 18d, so
    /// every valuation below is `<dollars>e6` and every bucket `<dollars>e18`.
    uint256 internal constant BOOKED = 133e6;

    AirlockHarness internal core;
    SettableAdapter internal adapter;

    function setUp() public {
        core = new AirlockHarness(GOVERNANCE, address(2));
        adapter = new SettableAdapter(BOOKED);
        _admit(address(adapter));
        core.seedBooked(address(adapter), BOOKED * 1e12);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                        the fixtures                        */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The standard bundle, with `trustBand: 1e18` - 100% of the book per
    /// second, the band switched effectively OFF - so the ladder and ceiling
    /// tests measure their own subject with clean numbers. The tests that
    /// measure the band itself admit through `_freshWithBand` at realistic
    /// scales; see the production-scale test for what ON looks like.
    function _admit(address who) internal {
        DataTypes.AdmissionParams memory p = DataTypes.AdmissionParams({
            exposureCap: 1_000_000e6, haircut: 0, trustBand: 1e18, staleness: 1 days, harvestCadence: 1 days, validAt: 0
        });
        vm.prank(GOVERNANCE);
        core.listAdapter(who, p);
    }

    /// @dev The reference VFE, registered and stocked. The pool legs are derived
    /// so I2 and I3 hold on entry: a fixture that breaks them is not a state the
    /// protocol can reach, and every assertion here would be measuring a fiction.
    function _seedReference(bytes32 ccy) internal {
        core.seedVfe(ccy, SR, SF, XR, YF, 0, ZF, WF, CU);
        core.seedBuckets(ccy, HU, QU, BU);
        core.register(ccy);
    }

    /// @dev CM Example 7's opening state, whole.
    function _seedExample7() internal {
        _seedReference(CCY);
        core.seedFloat(FLOAT);
    }

    /// @dev The adapter falls to `valueE6`, and the mark is taken against a zero
    /// USDC balance so custody is the adapter alone - which is what makes the
    /// treatise's numbers land unmodified.
    function _markAt(uint256 valueE6) internal returns (int256) {
        adapter.set(valueE6);
        return core.doMark(address(adapter), 0);
    }

    function _escrow(bytes32 ccy) internal view returns (uint256 eU) {
        (,,,,,,,, eU) = core.row(ccy);
    }

    function _headroom(bytes32 ccy) internal view returns (uint256) {
        (uint256 sU, uint256 sR,,,,,,,) = core.row(ccy);
        return sU - sR;
    }

    function _hub(bytes32 ccy) internal view returns (uint256 hU) {
        (,,,,,,, hU,) = core.row(ccy);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    P4 - the gain branch                    */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The P4 row: `(+y, 0, 0, 0, 0 | +y, +y)`. Recognized yield lands as
    /// headroom, so the headroom (`C_U`) reserve refills before anything overflows to
    /// vault liquidity through P5.
    function test_mark_booksTheP4Row() public {
        _seedExample7();

        int256 y = _markAt(143e6);

        assertEq(y, 10e18, "the mark is not the change since the last reading");
        assertEq(_escrow(CCY), EU + 10e18, "E_U did not take the gain");
        assertEq(_headroom(CCY), CU + 10e18, "the gain did not land as headroom");
        assertEq(core.floatOf(), FLOAT, "the float moved on a gain");
    }

    /// @dev The cross-VFE split is proportional to E_U (map D-G). The second
    /// currency carries a third of the escrow, so it takes a third of the gain.
    function test_mark_spreadsTheGainProportionalToEscrow() public {
        _seedExample7();
        core.seedVfe(CCY2, SR / 2, SF / 2, XR / 2, YF / 2, 0, ZF / 2, WF / 2, CU / 2);
        core.register(CCY2);
        uint256 escrow2 = _escrow(CCY2);

        // The book opens two dollars above M_U, Example 7's slack, so the
        // recognized ceiling clears the whole 148 and the split alone is what
        // is measured. The old seeding left the book at 133 against an M_U of
        // 183.5 - custody nowhere near the escrow it backs - which is exactly
        // the state the ceiling now refuses to deepen.
        uint256 booked = EU + escrow2 + FLOAT + 2e18;
        core.seedBooked(address(adapter), booked);

        _markAt((booked / 1e12) + 148e6);

        uint256 total = EU + escrow2;
        assertEq(_escrow(CCY) - EU, (148e18 * EU) / total, "the first VFE's share is not proportional");
        assertEq(_escrow(CCY2) - escrow2, (148e18 * escrow2) / total, "the second VFE's share is not proportional");
    }

    /// @dev A gain with no live escrow has no P4 destination. It is not lost and
    /// not an error: it rests as slack - real backing with no claimant yet - and
    /// the book still advances, so `M_U <= value(AUM)` holds for a protocol
    /// whose adapters earn before its first currency exists.
    function test_mark_aGainWithNoLiveEscrowRestsAsSlack() public {
        core.seedFloat(FLOAT);

        int256 y = _markAt(143e6);

        assertEq(y, 10e18, "the gain was not observed");
        assertEq(core.bookedOf(address(adapter)), 143e18, "the book did not advance to the reading");
        assertEq(core.floatOf(), FLOAT, "the float absorbed a gain it has no row for");
    }

    /// @dev A mark that finds nothing changed writes nothing.
    function test_mark_anUnchangedPositionBooksNothing() public {
        _seedExample7();

        int256 y = _markAt(BOOKED);

        assertEq(y, 0, "an unchanged position reported a mark");
        assertEq(_escrow(CCY), EU, "E_U moved on a zero mark");
        assertEq(core.floatOf(), FLOAT, "the float moved on a zero mark");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                  P4 - the gain ceilings                    */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The recognized ceiling, at the review's own fixture: the books sum
    /// to exactly M_U, the sibling falls to 6 unmarked, the target rises 10
    /// and is the one marked. `recognized` prices the sibling at its live 6,
    /// so only 6 of the 10 books - without the ceiling M_U ends at 141 against
    /// custody of 137, I7 broken by the branch that computed both sides. The
    /// remainder is deferred, not confiscated: the sibling's own mark absorbs
    /// its standing loss, and the target's next mark books the rest.
    function test_mark_aGainNeverOutrunsRecognizedCustody() public {
        _seedExample7();
        SettableAdapter sibling = new SettableAdapter(10e6);
        _admit(address(sibling));
        core.seedBooked(address(sibling), 10e18);
        core.seedBooked(address(adapter), 121e18); // the two books are M_U's 131, no slack
        sibling.set(6e6);
        adapter.set(131e6);

        int256 y = core.doMark(address(adapter), 0);

        assertEq(y, 6e18, "the gain outran what custody supports");
        assertEq(core.bookedOf(address(adapter)), 127e18, "the book advanced past what booked");
        assertLe(core.floatOf() + _escrow(CCY), 137e18, "M_U outran the custody backing it");

        core.doMark(address(sibling), 0); // absorbs the sibling's standing 4
        vm.warp(block.timestamp + 1);
        int256 rest = core.doMark(address(adapter), 0);

        assertEq(rest, 4e18, "the deferred gain did not re-present");
        assertEq(core.bookedOf(address(adapter)), 131e18, "the book did not close on the reading");
    }

    /// @dev The trust band separates honest yield from a fabrication by speed:
    /// a jump books only the band integrated over the time since the book last
    /// advanced, and the remainder re-presents at later marks. Same-block
    /// marks add nothing, so the jump cannot be walked in through many small
    /// marks either - repeated marks integrate to the one allowance.
    function test_mark_aGainBooksNoFasterThanTheTrustBand() public {
        SettableAdapter fresh = new SettableAdapter(100e6);
        DataTypes.AdmissionParams memory p = DataTypes.AdmissionParams({
            exposureCap: 1_000_000e6,
            haircut: 0,
            trustBand: 1e14, // 0.01% of the book per second
            staleness: 1 days,
            harvestCadence: 1 days,
            validAt: 0
        });
        vm.prank(GOVERNANCE);
        core.listAdapter(address(fresh), p);
        core.seedBooked(address(fresh), 100e18);
        core.doMark(address(fresh), 0); // the true first mark spends the principal grant and starts the clock

        vm.warp(101); // one hundred seconds on the clock
        fresh.set(105e6);

        assertEq(core.doMark(address(fresh), 0), 1e18, "the band did not clamp the jump");
        assertEq(core.bookedOf(address(fresh)), 101e18, "the book advanced past what booked");
        assertEq(core.doMark(address(fresh), 0), 0, "a same-block re-mark booked something");

        vm.warp(501); // four hundred seconds buys 4.04, so the remaining 4 books whole
        assertEq(core.doMark(address(fresh), 0), 4e18, "the remainder did not re-present");
        assertEq(core.bookedOf(address(fresh)), 105e18, "the book did not close on the reading");
    }

    /// @dev The review's collapse-then-recover bypass: a zero READING returns
    /// the book to zero, and a zero book must not re-arm the first-mark
    /// principal grant - a collapsed-then-recovered feed is the Summer.fi
    /// mechanism, and arming it was free (slack covered the collapse). A
    /// recovered book rates on the clock, the cap standing in only as the
    /// base a zero book cannot provide.
    function test_mark_aZeroReadingDoesNotRearmThePrincipalGrant() public {
        SettableAdapter fresh = new SettableAdapter(10e6);
        DataTypes.AdmissionParams memory p = DataTypes.AdmissionParams({
            exposureCap: 1_000_000e6,
            haircut: 0,
            trustBand: 1e12, // 8.64% of the base per day
            staleness: 1 days,
            harvestCadence: 1 days,
            validAt: 0
        });
        vm.prank(GOVERNANCE);
        core.listAdapter(address(fresh), p);
        core.seedBooked(address(fresh), 10e18);
        core.doMark(address(fresh), 0); // the true first mark; the grant is spent

        fresh.set(0);
        core.doMark(address(fresh), 0); // the book returns to zero, free of charge

        fresh.set(1_000_000e6);
        assertEq(core.doMark(address(fresh), 0), 0, "the zero book re-armed the grant in-block");

        vm.warp(block.timestamp + 1 days);
        assertEq(core.doMark(address(fresh), 0), 86_400e18, "the recovered book did not rate on the clock");
    }

    /// @dev Finding 2's spam scenario: the clock advances by what a mark
    /// CONSUMED, so a no-op mark - a flat adapter, here - moves nothing, and
    /// spam that reads as keeper activity cannot burn the allowance honest
    /// yield accrues under. Three hundred quiet seconds book three hundred
    /// seconds' worth, however many flat marks landed inside them.
    function test_mark_aNoOpMarkDoesNotBurnTheAllowance() public {
        SettableAdapter fresh = _freshWithBand(100e6, 1e14);
        core.seedBooked(address(fresh), 100e18);
        core.doMark(address(fresh), 0); // the first mark starts the clock at t = 1

        vm.warp(101);
        assertEq(core.doMark(address(fresh), 0), 0, "a flat mark booked");
        vm.warp(201);
        assertEq(core.doMark(address(fresh), 0), 0, "a flat mark booked");

        vm.warp(301);
        fresh.set(105e6);
        assertEq(core.doMark(address(fresh), 0), 3e18, "the no-op marks burned the allowance");
    }

    /// @dev The exact version: a partial gain advances the clock in
    /// proportion to the allowance it consumed, so the unconsumed window
    /// carries. Consuming a fifth of five hundred seconds leaves four hundred
    /// standing, and the same-block follow-up books exactly what they earn on
    /// the advanced book.
    function test_mark_aPartialGainCarriesTheUnconsumedWindow() public {
        SettableAdapter fresh = _freshWithBand(100e6, 1e14);
        core.seedBooked(address(fresh), 100e18);
        core.doMark(address(fresh), 0); // the first mark starts the clock at t = 1

        vm.warp(501); // five hundred seconds: the allowance stands at 5
        fresh.set(101e6);
        assertEq(core.doMark(address(fresh), 0), 1e18, "the gain did not book whole");

        // A fifth consumed, so the clock sits at 101 and four hundred seconds
        // carry: 101 * 1e14 * 400 / 1e18 on the advanced book.
        fresh.set(110e6);
        assertEq(core.doMark(address(fresh), 0), 4.04e18, "the unconsumed window did not carry");
        assertEq(core.bookedOf(address(fresh)), 105.04e18, "the book did not take both bookings");
    }

    /// @dev The band at its production scale: sUSDS accrues ~3.52% APY, a
    /// per-second rate near 1.12e9, so a day admits about a hundredth of a
    /// percent of the book and a five-dollar jump on a hundred-dollar book
    /// books under a cent. The fixture's 1e18 elsewhere is the band switched
    /// OFF so the ladder tests measure the ladder; this is what ON looks like.
    function test_mark_theBandAtProductionScaleAdmitsBasisPoints() public {
        SettableAdapter fresh = _freshWithBand(100e6, 1.12e9);
        core.seedBooked(address(fresh), 100e18);
        core.doMark(address(fresh), 0); // the first mark starts the clock

        vm.warp(block.timestamp + 1 days);
        fresh.set(105e6);
        assertEq(core.doMark(address(fresh), 0), 9.6768e15, "a day did not admit a day's trust");
    }

    /// @dev One admission bundle per band-sensitive test, the band being the
    /// one thing they vary.
    function _freshWithBand(uint256 valueE6, uint256 band) internal returns (SettableAdapter fresh) {
        fresh = new SettableAdapter(valueE6);
        DataTypes.AdmissionParams memory p = DataTypes.AdmissionParams({
            exposureCap: 1_000_000e6, haircut: 0, trustBand: band, staleness: 1 days, harvestCadence: 1 days, validAt: 0
        });
        vm.prank(GOVERNANCE);
        core.listAdapter(address(fresh), p);
    }

    /// @dev A fresh position has no book to rate against, so its first mark is
    /// bounded by the principal the protocol chose to put at risk - the
    /// exposure cap, in its one other job beside the admission sentinel.
    function test_mark_theFirstMarkIsBoundedByPrincipal() public {
        SettableAdapter fresh = new SettableAdapter(80e6);
        DataTypes.AdmissionParams memory p = DataTypes.AdmissionParams({
            exposureCap: 50e6, haircut: 0, trustBand: 1e18, staleness: 1 days, harvestCadence: 1 days, validAt: 0
        });
        vm.prank(GOVERNANCE);
        core.listAdapter(address(fresh), p);

        int256 y = core.doMark(address(fresh), 0);

        assertEq(y, 50e18, "the first mark outran the principal bound");
        assertEq(core.bookedOf(address(fresh)), 50e18, "the book advanced past the principal");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                 P4- - stage 1, the slack                   */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Slack absorbs first with **no bucket entry at all**: nothing booked
    /// was destroyed, so nothing books. `M_U = 131` against custody `133` leaves
    /// two dollars, and a loss inside them moves not one ledger term.
    function test_mark_slackAbsorbsWithNoBucketEntry() public {
        _seedExample7();

        int256 y = _markAt(BOOKED - 2e6);

        assertEq(y, -2e18, "the loss was not observed");
        assertEq(core.floatOf(), FLOAT, "the float absorbed a loss the slack covered");
        assertEq(_escrow(CCY), EU, "E_U moved while slack still stood");
        assertEq(_hub(CCY), HU, "the hub moved while slack still stood");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*              P4- - stage 2, the Vault claim                */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev CM Example 7(i). `y = -5`: slack absorbs 2, and the residual 3 books
    /// against the float. No VFE bucket moves; RR is untouched.
    function test_mark_example7i_theFloatAbsorbsFirst() public {
        _seedExample7();

        int256 y = _markAt(128e6);

        assertEq(y, -5e18, "the mark is not the change since the last reading");
        assertEq(core.floatOf(), 17e18, "A_U did not take the residual");
        assertEq(_escrow(CCY), EU, "a VFE bucket moved while the float still stood");
        assertEq(_headroom(CCY), CU, "RR moved on a loss the float covered");
    }

    /// @dev CM Example 7(ii). `y = -30`: slack 2, then `A_U 20 -> 0`, then
    /// `H_U 3 -> 0`, then `Q_U 2 -> 0`, and the last 3 books `C_U 5 -> 2`. The
    /// order is the mechanism, so each stage is asserted where the treatise
    /// leaves it, and the escrow identity is checked at the end: `E_U = 103`.
    function test_mark_example7ii_walksTheLedgerStagesInOrder() public {
        _seedExample7();

        int256 y = _markAt(103e6);

        assertEq(y, -30e18, "the mark is not the change since the last reading");
        assertEq(core.floatOf(), 0, "A_U did not drain first");
        assertEq(_hub(CCY), 0, "H_U did not drain second");
        (uint256 qU, uint256 bU) = core.bucketsOf(CCY);
        assertEq(qU, 0, "Q_U did not drain third");
        assertEq(_headroom(CCY), 2e18, "C_U did not take exactly the remainder, last");
        assertEq(bU, BU, "the Beta claim absorbed while vault equity still stood");
        assertEq(_escrow(CCY), 103e18, "the escrow identity does not close at 103");
    }

    /// @dev Headroom is last on purpose: a collateral event degrades repricing
    /// capacity only as a final resort. A loss the hub and the fee bucket cover
    /// between them leaves `C_U` - and therefore RR, and therefore lambda -
    /// exactly where it was.
    function test_mark_headroomIsSpentLast() public {
        _seedExample7();

        _markAt(BOOKED - 27e6); // slack 2, float 20, then 3 of the hub's 3

        assertEq(_hub(CCY), 0, "the hub did not absorb before headroom");
        assertEq(_headroom(CCY), CU, "headroom was spent while the hub still had depth");
    }

    /// @dev The per-VFE stages spread proportional to E_U. Two identical VFEs
    /// carry identical escrow, so a loss past the float splits down the middle.
    /// The book opens two dollars above `M_U` so the slack stage still runs, as
    /// it does everywhere in Example 7.
    function test_mark_theLedgerStagesSpreadProportionalToEscrow() public {
        _seedReference(CCY);
        _seedReference(CCY2);
        core.seedFloat(0);
        core.seedBooked(address(adapter), (2 * EU) + 2e18);

        _markAt(2 * 111e6 + 2e6 - 6e6); // slack 2, then 4 across two equal hubs

        assertEq(_hub(CCY), HU - 2e18, "the first hub did not take half");
        assertEq(_hub(CCY2), HU - 2e18, "the second hub did not take half");
    }

    /// @dev A VFE whose bucket is thinner than its proportional share takes what
    /// it has, and the overflow re-spreads across the rest rather than stalling
    /// the stage - the reference model's `pro_rata_capped`. Hubs of 3 and 1
    /// against a need of 3: the first round's floors give one apiece, and the
    /// second round finds only the deep hub still open.
    function test_mark_theSpreadRefillsAroundAThinBucket() public {
        _seedReference(CCY);
        core.seedVfe(CCY2, SR, SF, XR, YF, 0, ZF, WF, CU);
        core.seedBuckets(CCY2, 1e18, QU, BU); // a hub a third the size
        core.register(CCY2);
        core.seedFloat(0);

        uint256 escrow2 = _escrow(CCY2);
        core.seedBooked(address(adapter), EU + escrow2 + 2e18);

        _markAt(111e6 + 109e6 + 2e6 - 5e6); // slack 2, then 3 against hubs of 3 and 1

        assertEq(_hub(CCY2), 0, "the thin hub was not drained");
        assertEq(_hub(CCY), HU - 2e18, "the deep hub did not absorb the overflow");
    }

    /// @dev The stage closes to the wei. Escrows of 111 and 109 against a need
    /// of one micro-dollar leave both proportional shares short by a wei that
    /// neither round can place - the floors take it and the re-spread's own
    /// floors take it again - so the finisher assigns it outright. Without that
    /// pass the ladder would carry a residue to the collateral door and refuse a
    /// mark it could have booked.
    function test_mark_theSpreadFinisherClosesWhatTheFloorsStrand() public {
        _seedReference(CCY);
        core.seedVfe(CCY2, SR, SF, XR, YF, 0, ZF, WF, CU);
        core.seedBuckets(CCY2, HU, 0, BU); // escrow 109 against the first's 111
        core.register(CCY2);
        core.seedFloat(0);

        uint256 mU = EU + _escrow(CCY2);
        core.seedBooked(address(adapter), mU);

        _markAt((mU / 1e12) - 1); // a need of one micro-dollar, indivisibly split

        assertEq(_hub(CCY) + _hub(CCY2), (2 * HU) - 1e12, "the stage left the stranded wei unplaced");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*           P4- - stage 3, the forced realization            */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev CM Example 7(iii), the case that falsified the pre-E-7 ladder. The
    /// ledger stages absorb 32 and the residual 8 realizes vault position equity
    /// through P8: the raise lands in `H_U` and the existing `H_U` row writes it
    /// straight down, so `S_U` and `S_R` both fall by 8 and the hub ends where
    /// it started. Beta and Fiat are untouched throughout.
    function test_mark_example7iii_forcedRealizationRaisesThroughP8() public {
        _seedExample7();
        (uint256 sU0, uint256 sR0,,,,,,,) = core.row(CCY);

        int256 y = _markAt(93e6);

        (uint256 sU1, uint256 sR1,,,,,,,) = core.row(CCY);
        assertEq(y, -40e18, "the mark is not the change since the last reading");
        assertEq(sR0 - sR1, 8e18, "the realization did not consume 8 of R");
        assertEq(sU0 - sU1, 5e18 + 8e18, "S_U did not give up the headroom stage plus the raise");
        assertEq(_hub(CCY), 0, "the raise was left sitting in the hub");
        (, uint256 bU) = core.bucketsOf(CCY);
        assertEq(bU, BU, "the Beta claim absorbed while vault equity still stood");
        assertEq(_escrow(CCY), EU - 3e18 - 2e18 - 5e18 - 8e18, "the escrow identity does not close");
    }

    /// @dev The realization is rate-neutral: P8 exercises R against commensurate
    /// fiat, so `P_R` holds and no other holder is repriced by the impairment.
    function test_mark_forcedRealizationIsRateNeutral() public {
        _seedExample7();
        (, uint256 sR0, uint256 sF0,,,,,,) = core.row(CCY);

        _markAt(93e6);

        (, uint256 sR1, uint256 sF1,,,,,,) = core.row(CCY);
        assertEq((sF1 * 1e18) / sR1, (sF0 * 1e18) / sR0, "P_R moved through the realization");
    }

    /// @dev Realization spreads pro-rata across liquid realizable capacity, and
    /// two VFEs of unequal depth make the shares indivisible. The stage still
    /// raises the need exactly: its own floor finisher places what the
    /// proportional pass could not, so the residual reaches zero rather than
    /// carrying a wei to the collateral door.
    function test_mark_forcedRealizationClosesToTheWeiAcrossVfes() public {
        _seedReference(CCY);
        core.seedVfe(CCY2, SR, SF, XR, SF - WF - (ZF / 2), 0, ZF / 2, WF, CU); // shallower parked book
        core.seedBuckets(CCY2, HU, QU, BU);
        core.register(CCY2);
        core.seedFloat(0);

        uint256 mU = EU + _escrow(CCY2);
        core.seedBooked(address(adapter), mU);
        (, uint256 firstR0,,,,,,,) = core.row(CCY);
        (, uint256 secondR0,,,,,,,) = core.row(CCY2);

        // 20 of ledger stages across the two, then 30 of realization.
        _markAt((mU - 50e18) / 1e12);

        (, uint256 firstR1,,,,,,,) = core.row(CCY);
        (, uint256 secondR1,,,,,,,) = core.row(CCY2);
        assertGt(firstR0 - firstR1, 0, "the deeper VFE realized nothing");
        assertGt(secondR0 - secondR1, 0, "the shallower VFE realized nothing");
        assertEq((firstR0 - firstR1) + (secondR0 - secondR1), 30e18, "the realization did not close on the exact need");
    }

    /// @dev CM Example 7(iv), catastrophic. The ledger stages and the whole
    /// liquid capacity together fall short, which in CM is collateral-driven
    /// termination - the third door into Theorem 2. That door runs the
    /// termination procedure #54 owns and which does not exist, so the mark
    /// refuses. **Nothing is written**: booking half a catastrophic loss would
    /// leave the senior claimants carrying the rest with no entry saying so.
    function test_mark_example7iv_revertsAtTheCollateralDoor() public {
        _seedExample7();

        adapter.set(13e6);
        vm.expectPartialRevert(Errors.AIRLOCK__CollateralTerminationRequired.selector);
        core.doMark(address(adapter), 0);

        assertEq(core.floatOf(), FLOAT, "the refused mark still spent the float");
        assertEq(_escrow(CCY), EU, "the refused mark still moved the ledger");
        assertEq(core.bookedOf(address(adapter)), BOOKED * 1e12, "the refused mark still advanced the book");
    }

    /// @dev A VFE holding nothing but rent has escrow to lose and no stage that
    /// can take it: the Beta bucket is behind the collateral door, so the ladder
    /// reaches that door rather than reaching into a senior claim.
    function test_mark_aVfeWithOnlyRentOffersNoStage() public {
        core.seedVfe(CCY, 0, 0, 0, 0, 0, 0, 0, 0);
        core.seedBuckets(CCY, 0, 0, 10e18);
        core.register(CCY);
        core.seedBooked(address(adapter), 10e18);

        adapter.set(5e6);
        vm.expectPartialRevert(Errors.AIRLOCK__CollateralTerminationRequired.selector);
        core.doMark(address(adapter), 0);

        (, uint256 bU) = core.bucketsOf(CCY);
        assertEq(bU, 10e18, "the Beta claim was reached");
    }

    /// @dev A VFE whose fiat supply has dusted away against a live R supply
    /// prices nothing - `P_R` floors to zero - so it offers no realizable
    /// capacity. Reachable rather than fabricated: I2, I3 and I5 all hold here,
    /// the last because D collapses to rho alone and the coverage sum still
    /// lands inside its band.
    function test_mark_aVfeWithNoPriceOffersNoCapacity() public {
        core.seedVfe(CCY, 100e18, 50, 1e18, 50, 99e18, 0, 0, 0);
        core.register(CCY);
        core.seedFloat(0);
        core.seedBooked(address(adapter), 100e18);

        adapter.set(99e6);
        vm.expectPartialRevert(Errors.AIRLOCK__CollateralTerminationRequired.selector);
        core.doMark(address(adapter), 0);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                        the guards                          */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The aggregate read-gas floor, priced per admitted adapter. A caller
    /// arriving under it could starve a read into `(false, 0)` and turn its own
    /// shortfall into a silent sibling, so the loop refuses before the first
    /// read. The shape is the production one - an underfunded outer call - not
    /// a fabricated gas level inside the library.
    function test_mark_revertsWhenTheCallerCannotFundTheReads() public {
        _seedExample7();

        vm.expectRevert(Errors.AYC__InsufficientGasForRead.selector);
        core.doMark{gas: 150_000}(address(adapter), 0);
    }

    function test_mark_revertsForAnUnadmittedAdapter() public {
        _seedExample7();
        address stranger = address(new SettableAdapter(1e6));

        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__NotAdmitted.selector, stranger));
        core.doMark(stranger, 0);
    }

    /// @dev There is no signed input without a valuation, so a silent target is
    /// a revert rather than an invented zero - which would fabricate a total
    /// loss - or an invented book, which would conceal a real one.
    function test_mark_revertsWhenTheTargetIsSilent() public {
        _seedExample7();
        address broken = address(new RevertingAdapter());
        _admit(broken);

        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__AdapterUnreadable.selector, broken));
        core.doMark(broken, 0);
    }

    /// @dev Finding 5's control pair: an oversized return is contained at the
    /// read - unreadable, not fatal. The rogue's own mark refuses for want of
    /// a valuation; a healthy adapter beside it marks exactly as it would
    /// alone, where an uncontained decode panicked the shared loop and made
    /// the healthy adapter unmarkable.
    function test_mark_anOversizedSiblingCannotBrickTheHealthyMark() public {
        _seedExample7();
        address rogue = address(new OversizedAdapter());
        _admit(rogue);

        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__AdapterUnreadable.selector, rogue));
        core.doMark(rogue, 0);

        assertEq(_markAt(128e6), -5e18, "the oversized sibling changed the healthy mark");
    }

    /// @dev A silent SIBLING is survivable, and carries its last booked balance:
    /// silence is not evidence of loss, so it contributes neither slack nor
    /// impairment and the target's own mark books exactly as it would alone.
    /// The two books together are Example 7's custody of 133, so the loss of 5
    /// lands exactly where that example leaves it.
    function test_mark_aSilentSiblingCarriesItsBook() public {
        _seedExample7();
        address broken = address(new RevertingAdapter());
        _admit(broken);
        core.seedBooked(broken, 40e18);
        core.seedBooked(address(adapter), 93e18);

        _markAt(88e6);

        assertEq(core.floatOf(), 17e18, "the silent sibling changed what the target's loss booked");
    }

    /// @dev An unbooked sibling GAIN is floored at its book, so it can never
    /// conceal this adapter's impairment. Without that floor the sibling's 50
    /// would swallow the loss here, and booking that same gain later would push
    /// `M_U` back above custody with nothing recording it.
    function test_mark_aSiblingGainCannotConcealImpairment() public {
        _seedExample7();
        address sibling = address(new SettableAdapter(50e6));
        _admit(sibling);
        core.seedBooked(sibling, 0);

        _markAt(128e6);

        assertEq(core.floatOf(), 17e18, "a sibling's unbooked gain absorbed an impairment");
    }

    /// @dev A sibling LOSS is left in and absorbs here, which is conservative
    /// and cannot double-book: the sibling's own mark afterwards finds the
    /// residual already taken and books nothing further.
    function test_mark_aSiblingLossAbsorbsOnceAndOnlyOnce() public {
        _seedExample7();
        SettableAdapter sibling = new SettableAdapter(10e6);
        _admit(address(sibling));
        core.seedBooked(address(sibling), 10e18);
        core.seedBooked(address(adapter), 123e18); // the two books are Example 7's 133
        sibling.set(6e6); // an unmarked 4 of impairment

        _markAt(120e6); // slack 2, so 1 of its own loss plus the sibling's 4
        assertEq(core.floatOf(), FLOAT - 5e18, "the sibling's standing loss was not restored");

        uint256 floatAfter = core.floatOf();
        core.doMark(address(sibling), 0);
        assertEq(core.floatOf(), floatAfter, "the sibling's loss booked a second time");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                        properties                          */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The backing invariant `M_U <= value(AUM)` is what the whole ladder
    /// exists to maintain, and it must survive both directions. Any mark this
    /// fixture accepts leaves it standing.
    function test_fuzz_mark_backingInvariantSurvivesEitherSign(uint256 value) public {
        _seedExample7();
        value = bound(value, 93e6, 400e6); // above 93, the door is out of reach

        _markAt(value);

        uint256 mU = core.floatOf() + _escrow(CCY);
        assertLe(mU, value * 1e12, "M_U outran the custody backing it");
    }

    /// @dev I1 per VFE: whatever stage the ladder stops at, the escrow identity
    /// closes over the four buckets it left behind.
    function test_fuzz_mark_theEscrowIdentityClosesAtEveryStage(uint256 value) public {
        _seedExample7();
        value = bound(value, 93e6, 400e6);

        _markAt(value);

        (uint256 sU,,,,,,, uint256 hU, uint256 eU) = core.row(CCY);
        (uint256 qU, uint256 bU) = core.bucketsOf(CCY);
        assertEq(eU, sU + qU + bU + hU, "I1 broke inside the ladder");
    }

    /// @dev The realization stage never quotes capacity it cannot draw: the
    /// quote verifies against the passage's own floor/ceil arithmetic rather
    /// than margining, so the only revert a deep mark may surface is the
    /// collateral door. Fuzzed over five of the state's seven dimensions -
    /// `wF = 0` included, where the service reserve vanishes and the ceiling
    /// is the whole pool - and a mark that SUCCEEDS must rest where the close
    /// allows: `S_R` zeroed with fiat behind is I5's to refuse, so the quote
    /// must never produce it (findings 6 and 7 of the ceilings review).
    function test_fuzz_mark_quotedCapacityIsAlwaysDrawable(uint256 sR, uint256 zR, uint256 zF, uint256 yF, uint256 wF)
        public
    {
        sR = bound(sR, 1e18, 400e18);
        zR = bound(zR, 0, sR - 1); // the pool leg stays nonzero
        zF = bound(zF, 0, 600e18);
        yF = bound(yF, 1, 1500e18);
        wF = bound(wF, 0, 600e18);
        core.seedVfe(CCY, sR, wF + yF + zF, sR - zR, yF, zR, zF, wF, CU);
        core.register(CCY);
        core.seedFloat(0);

        // Only a state the protocol could rest in is worth measuring.
        try core.checkVfe(CCY) {}
        catch {
            return;
        }

        // Deeper than anything the ledger stages can cover, so the residual
        // reaches stage 3 and asks it for everything it has.
        adapter.set(0);
        try core.doMark(address(adapter), 0) {
            core.checkVfe(CCY);
        } catch (bytes memory reason) {
            assertEq(
                bytes4(reason),
                Errors.AIRLOCK__CollateralTerminationRequired.selector,
                "stage 3 quoted depth the passage refused"
            );
        }
    }

    function test_mark_gas() public {
        _seedExample7();
        _markAt(93e6);
        vm.snapshotGasLastCall("Airlock.mark (P4- through forced realization)");
    }
}
