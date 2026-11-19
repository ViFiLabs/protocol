// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {VARQMath} from "src/math/VARQMath.sol";

contract VARQMathTest is Test {
    function test_fuzz_grossUp_isTheCeiling(uint256 net, uint256 gamma) public pure {
        net = bound(net, 0, 1e30);
        gamma = bound(gamma, 0, 5e16);
        uint256 g = VARQMath.grossUp(net, gamma);
        assertEq(g, Math.mulDiv(net, 1e18, 1e18 - gamma, Math.Rounding.Ceil), "the single ceiling");
        assertEq(g - Math.mulDiv(g, gamma, 1e18, Math.Rounding.Ceil), net, "the net is the target, to the unit");
    }

    /// @notice The ceiling is the least gross whose net covers the target (D121): one gross less
    /// falls short, and the fee it leaves is exactly the fee's ceiling.
    function test_fuzz_grossUp_isTheLeast(uint256 net, uint256 gamma) public pure {
        net = bound(net, 1, 1e30);
        gamma = bound(gamma, 0, 5e16);
        uint256 g = VARQMath.grossUp(net, gamma);
        assertLt((g - 1) - Math.mulDiv(g - 1, gamma, 1e18, Math.Rounding.Ceil), net, "one gross less falls short");
        assertEq(g - net, Math.mulDiv(g, gamma, 1e18, Math.Rounding.Ceil), "the fee is its ceiling");
    }

    function test_grossUp_isTheIdentityWithoutAFee() public pure {
        assertEq(VARQMath.grossUp(1_234_567, 0), 1_234_567);
    }

    function test_fundedR_crossingBoundsBothFundingDirections() public pure {
        uint256 supply = 100e18;
        uint256 budget = 50e18;
        assertEq(VARQMath.fundedR(99e18, 1.25e18, budget, supply), 123.75e18);
        assertEq(VARQMath.fundedR(100e18, 1.25e18, budget, supply), 125e18);
        assertEq(VARQMath.fundedR(101e18, 1.25e18, budget, supply), 126e18);
        assertEq(VARQMath.fundedR(99e18, 0.5e18, budget, supply), 49.5e18);
        assertEq(VARQMath.fundedR(100e18, 0.5e18, budget, supply), 50e18);
        assertEq(VARQMath.fundedR(101e18, 0.5e18, budget, supply), 51e18);
        assertEq(VARQMath.fundedR(101e18, 1.25e18, 25e18, supply), 126e18);
        assertEq(VARQMath.fundedR(101e18, 1.25e18, 10e18, supply), 111e18);
        assertEq(VARQMath.fundedR(101e18, 1.25e18, 0, supply), 101e18);
        assertEq(VARQMath.fundedR(101e18, 1e18, budget, supply), 101e18);
        assertEq(VARQMath.fundedR(0, 0, budget, supply), 0);
    }

    function test_fundedR_floorsTheRedemptionLegOnBothSidesOfTheCrossing() public pure {
        assertEq(VARQMath.fundedR(3, 1.5e18, 2, 3), 4);
        assertEq(VARQMath.fundedR(4, 1.5e18, 2, 3), 5);
        assertEq(VARQMath.fundedR(3, 0.5e18, 0, 3), 1);
        assertEq(VARQMath.fundedR(4, 0.5e18, 0, 3), 2);
    }

    function test_fuzz_fundedR_appliesTheFrozenRateThenPar(uint256 deltaU, uint256 lam, uint256 sR) public pure {
        deltaU = bound(deltaU, 0, 1e30);
        lam = bound(lam, 0, 5e18);
        sR = bound(sR, 0, 1e30);
        uint256 firstLeg = Math.min(deltaU, sR);
        uint256 expected = Math.mulDiv(firstLeg, lam, 1e18) + (deltaU - firstLeg);
        assertEq(VARQMath.fundedR(deltaU, lam, 4e30, sR), expected);
    }

    function test_fuzz_fundedR_subsidyStaysWithinHeadroom(uint256 budget, uint256 deltaU, uint256 lam, uint256 sR)
        public
        pure
    {
        budget = bound(budget, 0, 4e30);
        deltaU = bound(deltaU, 0, 1e30);
        lam = bound(lam, 1e18, 5e18);
        sR = bound(sR, 0, 1e30);
        uint256 uncapped = Math.mulDiv(Math.min(deltaU, sR), lam, 1e18) + (deltaU - Math.min(deltaU, sR));
        assertEq(VARQMath.fundedR(deltaU, lam, budget, sR), Math.min(uncapped, deltaU + budget));
    }

    function test_fuzz_fundedR_parRemainderCanBeSplit(uint256 sR, uint256 tail, uint256 lam, uint256 budget)
        public
        pure
    {
        sR = bound(sR, 0, 1e30);
        tail = bound(tail, 0, 1e30);
        lam = bound(lam, 0, 5e18);
        budget = bound(budget, 0, 4e30);

        uint256 atCrossing = VARQMath.fundedR(sR, lam, budget, sR);
        assertEq(VARQMath.fundedR(sR + tail, lam, budget, sR), atCrossing + tail);
    }

    /// @notice Mints are sized against a high-precision bisection of the expansion curve.
    /// forge-config: default.fuzz.runs = 200
    /// forge-config: pr.fuzz.runs = 200
    /// forge-config: ci.fuzz.runs = 600
    function test_fuzz_differential_netForFtOut(
        uint256 ftOut,
        uint256 oR,
        uint256 lam,
        uint256 budget,
        uint256 xR,
        uint256 rho,
        uint256 sR
    ) public {
        oR = bound(oR, 100e18, 3_000e18);
        lam = bound(lam, 0, 3e18);
        budget = bound(budget, 0, 50_000e18);
        xR = bound(xR, 1_000e18, 10_000_000e18);
        uint256 yF = xR * bound(rho, 100, 3_000);
        ftOut = bound(ftOut, 1e15, 1e27);
        sR = bound(sR, xR, 5 * xR);

        uint256 got = VARQMath.netForFtOut(ftOut, oR, lam, budget, sR, xR, yF);
        string[] memory inputs = new string[](10);
        inputs[0] = "python3";
        inputs[1] = "test/differential/varq_math.py";
        inputs[2] = "expand";
        inputs[3] = vm.toString(ftOut);
        inputs[4] = vm.toString(oR);
        inputs[5] = vm.toString(lam);
        inputs[6] = vm.toString(budget);
        inputs[7] = vm.toString(sR);
        inputs[8] = vm.toString(xR);
        inputs[9] = vm.toString(yF);
        uint256 want = abi.decode(vm.ffi(inputs), (uint256));
        assertGe(got + 1, want, "the computed input covers the target");
        assertLe(got, want + want / 1e15 + 1_000, "within the root rounding tolerance");
    }
}
