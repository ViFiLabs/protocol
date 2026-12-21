// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {ExitMath} from "src/math/ExitMath.sol";
import {TerminationLib} from "src/lib/TerminationLib.sol";

/// @notice Exposes the internal exit-average rate of TerminationLib
contract ExitAverageRateHarness {
    function exitAverageRate(uint256 wF, uint256 xR, uint256 yF, uint256 pR) external pure returns (uint256) {
        return TerminationLib.exitAverageRate(wF, xR, yF, pR);
    }
}

/// @notice The top of the band terminateAt accepts: the circulating fiat over what an exit of all of it buys through
/// the vpAMM. Pins its zero cases and that it prices the same exit the NAV does, so a close at the top never owes
/// more than the exit value the NAV books for that fiat.
contract TerminationLibExitAverageRateTest is Test {
    uint256 internal constant WAD = 1e18;
    uint256 internal constant USDC_TO_WAD = 1e12;
    // The fixture's shape: a 1,333 fiat per redemption token rate and a 5% premium on a pool of 100k
    uint256 internal constant P_R = 1_333e18;
    uint256 internal constant X_R = 100_000e18;
    uint256 internal constant Y_F = 6_665_000e18;

    ExitAverageRateHarness internal h;

    function setUp() public {
        h = new ExitAverageRateHarness();
    }

    function test_exitAverageRate_isZeroWithoutAProtocolRate() public view {
        assertEq(h.exitAverageRate(1_000e18, X_R, Y_F, 0), 0);
    }

    function test_exitAverageRate_isZeroWithoutCirculatingFiat() public view {
        assertEq(h.exitAverageRate(0, X_R, Y_F, P_R), 0);
    }

    /// @dev A thousand wei of fiat buys under one wei of redemption token at a rate of 1,333, so the exit buys nothing
    function test_exitAverageRate_isZeroForDustFiat() public view {
        assertEq(h.exitAverageRate(1, X_R, Y_F, P_R), 0);
        assertEq(h.exitAverageRate(1_000, X_R, Y_F, P_R), 0);
    }

    /// @dev An emptied redemption side leaves nothing to buy
    function test_exitAverageRate_isZeroWithAnEmptyRedemptionReserve() public view {
        assertEq(h.exitAverageRate(1_000e18, 0, Y_F, P_R), 0);
        assertEq(h.exitAverageRate(1_000e18, 0, 0, P_R), 0);
    }

    /// @dev A pool with no fiat prices the exit at the protocol rate alone, rounded up
    function test_exitAverageRate_withNoFiatInThePoolIsTheProtocolRate() public view {
        uint256 rate = h.exitAverageRate(1_000e18, X_R, 0, P_R);
        assertGe(rate, P_R, "never below the protocol rate");
        assertLe(rate, P_R + 1e3, "and within a few rounding units of it");
    }

    /// @dev The rate grows with the size of the exit, since a larger exit walks further down the curve
    function test_exitAverageRate_growsWithTheExit() public view {
        uint256 small = h.exitAverageRate(1_000e18, X_R, Y_F, P_R);
        uint256 large = h.exitAverageRate(500_000e18, X_R, Y_F, P_R);
        assertGt(large, small);
    }

    /// @dev The exit the NAV prices is `optimalR` over the same reserves, rounded up to USDC precision. A close at the
    /// top owes the holders no more than that, never goes below the protocol rate, and never below the spot
    /// `pR + yF / xR` that every other door locks
    function testFuzz_exitAverageRate_agreesWithTheExitValueTheNavBooks(uint256 wF, uint256 xR, uint256 yF, uint256 pR)
        public
        view
    {
        wF = bound(wF, 1e15, 1e27);
        xR = bound(xR, 1e18, 1e27);
        yF = bound(yF, 1e18, 1e29);
        pR = bound(pR, 1e18, 1e22);

        uint256 exitR = ExitMath.optimalR(wF, xR, yF, pR);
        uint256 rate = h.exitAverageRate(wF, xR, yF, pR);
        if (exitR == 0) {
            assertEq(rate, 0, "no redemption token bought, no rate");
            return;
        }
        assertEq(rate, Math.mulDiv(wF, WAD, exitR, Math.Rounding.Ceil), "wF over the exit, rounded up");
        assertGe(rate, pR, "never below the protocol rate");
        assertGe(rate, pR + Math.mulDiv(yF, WAD, xR), "never below the spot");
        uint256 claim = Math.mulDiv(wF, 1e6, rate, Math.Rounding.Ceil);
        assertLe(claim, Math.ceilDiv(exitR, USDC_TO_WAD), "the claim at the top stays within the exit value");
    }
}
