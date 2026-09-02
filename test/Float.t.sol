// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ForkFixture} from "./ForkFixture.sol";
import {Addresses} from "src/Addresses.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ChainlinkRateSource} from "src/ChainlinkRateSource.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

contract FloatTest is ForkFixture {
    MetaVifi internal core;

    function setUp() public override {
        super.setUp();
        core = _deployCore();
        // lp stands in for the Task-9 float strategy: only the bound address may call
        // putFloat/drawFloat, so every happy-path test below binds it up front.
        core.setFloatStrategy(lp);
    }

    /// @dev Deploys a fresh, unbound MetaVifi, for the tests that need to observe behavior
    /// before setFloatStrategy has ever been called.
    function _deployCore() internal returns (MetaVifi) {
        return new MetaVifi(
            Addresses.USDC,
            Addresses.CNGN,
            address(new ChainlinkRateSource(Addresses.NGN_USD_FEED)),
            Addresses.CURVE_NG_FACTORY,
            Addresses.POOL_MANAGER
        );
    }

    /// @dev Checks both sides: aU must move, and the USDC must actually have left the
    /// caller and landed on the core. A version that credits aU without pulling the
    /// tokens would still pass an aU-only assertion.
    /// @dev Two deposits, of DIFFERENT sizes, because aU is an accumulator and the whole
    /// draw and deployment surface is bounded by it. A core that wrote `aU = amount`
    /// instead of `aU += amount` passes every single-deposit test in this file; two
    /// deposits of the same size would leave that mutation indistinguishable from the sum.
    /// The intermediate assertion is what makes the accumulation visible, and it is also
    /// the only place in this file where a putFloat is observed at anything but 500e6, so
    /// it is what rules out a hardcoded ceiling behind the revert test below.
    function test_putFloat_increasesAu() public {
        fundUSDC(lp, 500e6);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(core), 500e6);
        core.putFloat(200e6);
        assertEq(core.aU(), 200e6, "float after the first deposit");
        core.putFloat(300e6);
        vm.stopPrank();

        assertEq(core.aU(), 500e6, "float accumulates across deposits");
        assertEq(IERC20(Addresses.USDC).balanceOf(address(core)), 500e6, "core custodied the USDC");
        assertEq(IERC20(Addresses.USDC).balanceOf(lp), 0, "caller's USDC actually left");
    }

    /// @dev Checks both sides of the draw too: aU falls, the caller receives the USDC,
    /// and the core's own balance falls by the same amount — not just a bookkeeping
    /// decrement with no matching transfer.
    function test_drawFloat_returnsUsdc() public {
        fundUSDC(lp, 500e6);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(core), 500e6);
        core.putFloat(500e6);
        core.drawFloat(200e6);
        vm.stopPrank();

        assertEq(core.aU(), 300e6, "float after draw");
        assertEq(IERC20(Addresses.USDC).balanceOf(lp), 200e6, "returned");
        assertEq(IERC20(Addresses.USDC).balanceOf(address(core)), 300e6, "core balance fell by the draw");
    }

    /// @dev Asserts the exact custom error and its arguments, not a bare revert — a bare
    /// vm.expectRevert() would also pass against an unrelated failure such as an
    /// insufficient-balance revert from SafeERC20.
    function test_drawFloat_revertsAboveMaxDraw() public {
        fundUSDC(lp, 500e6);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(core), 500e6);
        core.putFloat(500e6);
        vm.expectRevert(abi.encodeWithSelector(MetaVifi.DrawExceedsMax.selector, 600e6, 500e6));
        core.drawFloat(600e6);
        vm.stopPrank();
    }

    /// @dev Before setFloatStrategy is ever called, floatStrategy is the zero address,
    /// so no real caller (never address(0) here) can pass the gate. Guards against a
    /// version that lets putFloat through until a strategy happens to be bound.
    function test_putFloat_revertsIfStrategyNotBound() public {
        MetaVifi unbound = _deployCore();
        fundUSDC(lp, 500e6);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(unbound), 500e6);
        vm.expectRevert(MetaVifi.NotFloatStrategy.selector);
        unbound.putFloat(500e6);
        vm.stopPrank();
    }

    /// @dev Mirrors the putFloat case for drawFloat: an unbound core refuses the draw
    /// gate before it ever reaches the maxDraw check.
    function test_drawFloat_revertsIfStrategyNotBound() public {
        MetaVifi unbound = _deployCore();
        vm.prank(lp);
        vm.expectRevert(MetaVifi.NotFloatStrategy.selector);
        unbound.drawFloat(0);
    }

    /// @dev Once bound to lp, a different address — including one that holds and has
    /// approved real USDC — must still be rejected. This is the test that would catch a
    /// gate checking "is msg.sender nonzero" instead of "is msg.sender the bound strategy".
    function test_putFloat_revertsIfCallerNotStrategy() public {
        fundUSDC(issuer, 500e6);
        vm.startPrank(issuer);
        IERC20(Addresses.USDC).approve(address(core), 500e6);
        vm.expectRevert(MetaVifi.NotFloatStrategy.selector);
        core.putFloat(500e6);
        vm.stopPrank();
    }

    /// @dev Same as above for drawFloat, seeded with real float from the bound strategy
    /// first, so the only thing under test is the caller check, not an empty float.
    function test_drawFloat_revertsIfCallerNotStrategy() public {
        fundUSDC(lp, 500e6);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(core), 500e6);
        core.putFloat(500e6);
        vm.stopPrank();

        vm.prank(issuer);
        vm.expectRevert(MetaVifi.NotFloatStrategy.selector);
        core.drawFloat(100e6);
    }

    /// @dev setUp already bound floatStrategy to lp once; a second bind, even to a
    /// different address and even from the deployer itself, must be refused.
    function test_setFloatStrategy_revertsIfAlreadyBound() public {
        vm.expectRevert(MetaVifi.FloatStrategyAlreadySet.selector);
        core.setFloatStrategy(makeAddr("otherStrategy"));
    }

    /// @dev Only the address that deployed the core (this test contract, via setUp's
    /// `new MetaVifi(...)`) may bind the strategy — not an arbitrary caller.
    function test_setFloatStrategy_revertsIfNotDeployer() public {
        MetaVifi unbound = _deployCore();
        vm.prank(lp);
        vm.expectRevert(MetaVifi.NotDeployer.selector);
        unbound.setFloatStrategy(lp);
    }

    /// @dev Binding to the zero address would leave floatStrategy indistinguishable from
    /// "never bound", permanently disabling the float — worth a guard because, unlike an
    /// address(this) default, this address is operator-supplied.
    function test_setFloatStrategy_revertsOnZeroAddress() public {
        MetaVifi unbound = _deployCore();
        vm.expectRevert(MetaVifi.ZeroFloatStrategy.selector);
        unbound.setFloatStrategy(address(0));
    }
}
