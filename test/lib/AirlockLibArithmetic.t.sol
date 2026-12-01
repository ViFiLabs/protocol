// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {AirlockLibHarness} from "test/utils/AirlockLibHarness.sol";

/// @notice Exact figures of `AirlockLib.capacityOf`, hand derived. The inputs are plain numbers chosen so that
/// each rounding step of the capacity moves the figure by one 6 dp unit if it changes: they pin the rounding of
/// each division and the size of each margin, which the state tests do not reach.
contract AirlockLibArithmeticTest is Test {
    AirlockLibHarness internal harness;

    function setUp() public {
        harness = new AirlockLibHarness();
    }

    /// @dev Parked tokens bind with no pool leg. `zStar = 5e12 - 1` redemption-token wei, so the capacity is 4
    /// units and not 5: the parked leg is floored, never rounded up.
    function test_capacityOf_floorsTheParkedLeg() public view {
        assertEq(harness.capacityOf(1e30, 5e12 - 1, 1e18, 0, 1e24, 2e24), 4);
    }

    /// @dev Budget arm. rate 2, `zStar = zR = 1e18 - 1`, spare parked fiat 1,000 (998 after the holdback),
    /// and a gap of 1,000 fiat wei, so `rStar = floor(998 * (1e24 + 1) / 1000) = 998e21`. Then
    /// `zStar + rStar = 998,000,999,999,999,999,999,999`, one wei under a unit boundary: a division that
    /// rounds up or a `zStar` that is one too many gives 998,001,000,000, and a holdback of 1 or 3 gives
    /// 999,000,999,999 or 997,000,999,999.
    function test_capacityOf_budgetArmRoundsDownAtAUnitBoundary() public view {
        uint256 xR = 1e24 + 1;
        // pullFiat = 2 * xR; q = 2; the gap is pullFiat + q - yF = 1,000
        uint256 yF = 2 * xR + 2 - 1000;
        assertEq(harness.capacityOf(1e18 - 1, 2e18 + 998, 2e18, xR, xR, yF), 998_000_999_999);
    }

    /// @dev Surplus arm, rate 3 (q = 3). The surplus beyond the floored redemption leg is 1 fiat wei and the
    /// spare parked fiat is 1 wei, which together cover the holdback of 2, so the whole residual is taken:
    /// `(1e18 + 1e24) / 1e12`.
    function test_capacityOf_surplusArmCountsTheSpareParkedFiat() public view {
        uint256 xR = 1e24;
        uint256 yF = 3 * xR + 3 + 1; // pullFiat + q + 1
        // zF = 3 * 1e18 + 1: zStar = 1e18 and one fiat wei is left over
        assertEq(harness.capacityOf(1e30, 3e18 + 1, 3e18, xR, xR, yF), 1_000_001_000_000);
    }

    /// @dev The same state with no spare parked fiat: the surplus alone does not cover the holdback, so none of
    /// the pool leg is taken and the capacity is the parked leg, 1e18 / 1e12.
    function test_capacityOf_surplusArmWithoutSpareFiatTakesNoPoolLeg() public view {
        uint256 xR = 1e24;
        uint256 yF = 3 * xR + 3 + 1;
        assertEq(harness.capacityOf(1e30, 3e18, 3e18, xR, xR, yF), 1_000_000);
    }

    /// @dev Surplus arm, rate 1 (q = 1, no spare parked fiat). The surplus beyond the floored redemption leg is
    /// 2 fiat wei, which covers the holdback of 2 only if the whole position is pulled. A residual of half the
    /// position draws half of it, 1 wei, so none of the pool leg is taken: the capacity is the parked leg,
    /// 1e18 / 1e12. A test that counts the whole surplus whatever the residual takes `sRes` as well, which
    /// gives 500,001,000,000.
    function test_capacityOf_surplusArmScalesTheSurplusByTheResidualShare() public view {
        uint256 xR = 1e24;
        uint256 yF = xR + 1 + 2; // pullFiat + q + 2
        assertEq(harness.capacityOf(1e30, 1e18, 1e18, xR / 2, xR, yF), 1_000_000);
    }

    /// @dev The same state with the residual at the whole position: all 2 wei of surplus arrive, the holdback
    /// is covered, and the whole residual is taken, `(1e18 + 1e24) / 1e12`.
    function test_capacityOf_surplusArmTakesTheWholeResidualWhenItDrawsTheWholeSurplus() public view {
        uint256 xR = 1e24;
        uint256 yF = xR + 1 + 2;
        assertEq(harness.capacityOf(1e30, 1e18, 1e18, xR, xR, yF), 1_000_001_000_000);
    }

    /// @dev Surplus arm at a rate just above 1, so one redemption-token wei costs 1 fiat wei and a fraction:
    /// `q` is 2, rounded up, and not 1. `zStar = zR = 1e18`, the spare parked fiat is 0 and
    /// `pullFiat = 1e24 + 1e6`. With `yF = pullFiat + 3` the surplus beyond `q` is 1, under the holdback of 2,
    /// so none of the pool leg is taken: 1e18 / 1e12. A `q` rounded down sees a surplus of 2 and gives
    /// 1,000,001,000,000.
    function test_capacityOf_surplusArmRoundsTheRedemptionLegCostUp() public view {
        uint256 xR = 1e24;
        uint256 yF = xR + 1e6 + 3;
        assertEq(harness.capacityOf(1e18, 1e18 + 1, 1e18 + 1, xR, xR, yF), 1_000_000);
    }
}
