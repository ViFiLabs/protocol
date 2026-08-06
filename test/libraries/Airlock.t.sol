// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {VARQ} from "src/libraries/VARQ.sol";
import {Errors} from "src/utils/Errors.sol";
import {AirlockHarness} from "test/utils/AirlockHarness.sol";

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
        core = new AirlockHarness();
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

        core.pull(CCY, r);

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
    function test_depthToHub_revertsPastTheRemovalBound() public {
        _seedPoolOnly();
        uint256 pR = (SF * WAD) / SR;
        uint256 removable = XR - VARQ.optimalR(XR, YF, pR, WF);

        vm.expectRevert(
            abi.encodeWithSelector(Errors.AIRLOCK__RemovalBoundExceeded.selector, CCY, removable + 1, removable)
        );
        core.pull(CCY, removable + 1);
    }

    /// @dev The removal bound is not what binds in practice, and that is worth
    /// pinning rather than discovering. Exercising `r` R needs `r P_R` fiat
    /// while a balanced pull brings only `r rho`, so each unit drains `Z_F` by
    /// `P_R - rho` - eight, at the reference VFE where `P_R = 18` and
    /// `rho = 10`. The effective limit is therefore `Z_F / (P_R - rho)`, and it
    /// sits well below `S^res_R`: a pull sized to the bound reverts on fiat,
    /// not on the bound. CM's `S^res_R` is a ceiling, not the constraint.
    function test_depthToHub_theFiatLegBindsBeforeTheRemovalBound() public {
        _seedPoolOnly();
        uint256 pR = (SF * WAD) / SR;
        uint256 removable = XR - VARQ.optimalR(XR, YF, pR, WF);

        // Past the bound it is the bound that speaks.
        vm.expectRevert(
            abi.encodeWithSelector(Errors.AIRLOCK__RemovalBoundExceeded.selector, CCY, removable + 1, removable)
        );
        core.pull(CCY, removable + 1);

        // At the bound it is the fiat leg, because the parked books cannot fund
        // the exercise however much depth the pool is willing to give up.
        vm.expectRevert();
        core.pull(CCY, removable);
    }

    /// @dev No naked burn: R leaves only with its fiat. Without enough parked
    /// fiat the exercise cannot happen, and reverting is the point - proceeding
    /// would raise P_R and reprice the VFE.
    function test_depthToHub_revertsWithoutFiatToExerciseAgainst() public {
        _seedWithParked(10e18, 1e18); // parked R, almost no parked fiat

        vm.expectRevert();
        core.pull(CCY, 5e18);
    }

    function test_depthToHub_revertsOnZero() public {
        _seedWithParked(10e18, 300e18);

        vm.expectRevert(Errors.AIRLOCK__ZeroAmount.selector);
        core.pull(CCY, 0);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                        properties                          */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The row holds at any size the bound admits: E_U still, C_U still,
    /// H_U up by exactly what S_U gave.
    function test_fuzz_depthToHub_rowHoldsAtAnySize(uint256 r) public {
        _seedWithParked(10e18, 300e18);
        uint256 pR = (SF * WAD) / SR;
        uint256 removable = XR - VARQ.optimalR(XR, YF, pR, WF);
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
