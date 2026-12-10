// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";

import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";

import {VARQLibHarness} from "test/utils/VARQLibHarness.sol";
import {Errors} from "src/utils/Errors.sol";

/// @notice The sizing of an exit that the pool's rounding left short of fiat: whole raw USDC units, rounded
/// down, and a revert once the exit would pay more than the bound under its sizing.
/// @dev A shortfall of more than a few fiat wei cannot be reached through the real pool, so the boundary
/// vectors for the bound run on the library through a harness.
contract VARQLibTest is Test {
    uint256 internal constant UNIT = 1e12; // redemption-token wei per raw USDC unit
    uint256 internal constant WAD = 1e18;
    uint256 internal constant SIZED_UNITS = 1_000_000;
    uint256 internal constant OPT_R = SIZED_UNITS * UNIT;

    VARQLibHarness internal harness = new VARQLibHarness();

    /// @dev Fiat available when the buy-back left the exercise `droppedUnits` whole units short, with the
    /// partial unit still there: at a rate of one fiat token per redemption token, `required` is `OPT_R`
    function _availableShortBy(uint256 droppedUnits) internal pure returns (uint256) {
        return OPT_R - droppedUnits * UNIT + (UNIT - 1);
    }

    function test_maxExitUnderpayUnits_isTen() public view {
        assertEq(harness.maxExitUnderpayUnits(), 10);
    }

    /// @notice A shortfall of one wei exercises one unit less.
    function test_exercisable_oneWeiShortDropsOneUnit() public view {
        assertEq(harness.exercisable(OPT_R, OPT_R - 1, OPT_R, WAD), OPT_R - UNIT);
    }

    /// @notice A gap of one unit exercises one unit less.
    function test_exercisable_oneUnitShortDropsOneUnit() public view {
        assertEq(harness.exercisable(OPT_R, OPT_R - UNIT, OPT_R, WAD), OPT_R - UNIT);
    }

    /// @notice A gap of exactly ten units is the bound and clears.
    function test_exercisable_tenUnitsClears() public view {
        assertEq(harness.exercisable(OPT_R, _availableShortBy(10), OPT_R, WAD), OPT_R - 10 * UNIT);
        assertEq(harness.exercisable(OPT_R, OPT_R - 10 * UNIT, OPT_R, WAD), OPT_R - 10 * UNIT);
    }

    /// @notice A gap of eleven units is over the bound and reverts with the exact shortfall.
    function test_exercisable_elevenUnitsReverts() public {
        uint256 available = _availableShortBy(11);
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__ExerciseShortfall.selector, available, OPT_R));
        harness.exercisable(OPT_R, available, OPT_R, WAD);
        available = OPT_R - 10 * UNIT - 1;
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__ExerciseShortfall.selector, available, OPT_R));
        harness.exercisable(OPT_R, available, OPT_R, WAD);
    }

    /// @notice The bound is in redemption tokens, so at a rate of 5 it takes five times the fiat gap.
    function test_exercisable_boundIsInRedemptionTokensAtARateOf5() public {
        uint256 rate = 5e18;
        uint256 required = Math.mulDiv(OPT_R, rate, WAD);
        assertEq(harness.exercisable(OPT_R, required - 10 * UNIT * 5, required, rate), OPT_R - 10 * UNIT);
        uint256 available = required - 11 * UNIT * 5;
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__ExerciseShortfall.selector, available, required));
        harness.exercisable(OPT_R, available, required, rate);
    }

    /// @notice For any rate, sizing and shortfall: the result is whole units, never above the sizing, its
    /// fiat never exceeds what is available, and it is the largest such amount; a revert means the gap is
    /// over the bound.
    function testFuzz_exercisable_roundsDownInTheProtocolsFavour(uint256 rateSeed, uint256 unitsSeed, uint256 shortSeed)
        public
        view
    {
        uint256 rate = bound(rateSeed, 1e18, 5_000e18);
        uint256 optR = bound(unitsSeed, 1, 5_000_000) * UNIT;
        uint256 required = Math.mulDiv(optR, rate, WAD);
        // the fiat gap runs from one wei to a little over eleven units' worth
        uint256 gap = bound(shortSeed, 1, Math.mulDiv(12 * UNIT, rate, WAD));
        if (gap > required) gap = required;
        uint256 available = required - gap;

        uint256 exercised;
        try harness.exercisable(optR, available, required, rate) returns (uint256 r) {
            exercised = r;
        } catch (bytes memory err) {
            assertEq(bytes4(err), Errors.Core__ExerciseShortfall.selector, "reverts with the shortfall");
            uint256 floored = (Math.mulDiv(available, WAD, rate) / UNIT) * UNIT;
            assertGt(optR - floored, 10 * UNIT, "and only over the bound");
            return;
        }
        assertEq(exercised % UNIT, 0, "whole raw USDC units");
        assertLe(exercised, optR, "never above the sizing");
        assertLe(Math.mulDiv(exercised, rate, WAD), available, "the burn never exceeds the fiat available");
        assertGt(Math.mulDiv(exercised + UNIT, rate, WAD, Math.Rounding.Ceil), available, "and no larger amount fits");
        assertLe(optR - exercised, 10 * UNIT, "within the bound");
    }
}
