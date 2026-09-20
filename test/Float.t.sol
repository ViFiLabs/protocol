// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ForkFixture} from "./ForkFixture.sol";
import {Addresses} from "src/Addresses.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

contract FloatTest is ForkFixture {
    MetaVifi internal metaVifi;

    function setUp() public override {
        super.setUp();
        metaVifi = _deployCore();
        // lp stands in for the Task-9 float strategy: only the bound address may call
        // putFloat/drawFloat, so every happy-path test below binds it up front.
        metaVifi.setVault(lp);
    }

    /// @dev Deploys a fresh, unbound MetaVifi, for the tests that need to observe behavior
    /// before setFloatStrategy has ever been called.
    function _deployCore() internal returns (MetaVifi) {
        return _deployGovernedCore(RR_MAX);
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
        IERC20(Addresses.USDC).approve(address(metaVifi), 500e6);
        metaVifi.putFloat(200e6);
        assertEq(metaVifi.aU(), 200e6, "float after the first deposit");
        metaVifi.putFloat(300e6);
        vm.stopPrank();

        assertEq(metaVifi.aU(), 500e6, "float accumulates across deposits");
        assertEq(IERC20(Addresses.USDC).balanceOf(address(metaVifi)), 500e6, "core custodied the USDC");
        assertEq(IERC20(Addresses.USDC).balanceOf(lp), 0, "caller's USDC actually left");
    }

    /// @dev Checks both sides of the draw too: aU falls, the caller receives the USDC,
    /// and the core's own balance falls by the same amount — not just a bookkeeping
    /// decrement with no matching transfer.
    function test_drawFloat_returnsUsdc() public {
        fundUSDC(lp, 500e6);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(metaVifi), 500e6);
        metaVifi.putFloat(500e6);
        metaVifi.drawFloat(200e6);
        vm.stopPrank();

        assertEq(metaVifi.aU(), 300e6, "float after draw");
        assertEq(IERC20(Addresses.USDC).balanceOf(lp), 200e6, "returned");
        assertEq(IERC20(Addresses.USDC).balanceOf(address(metaVifi)), 300e6, "core balance fell by the draw");
    }

    /// @dev Asserts the exact custom error and its arguments, not a bare revert — a bare
    /// vm.expectRevert() would also pass against an unrelated failure such as an
    /// insufficient-balance revert from SafeERC20.
    function test_drawFloat_revertsAboveMaxDraw() public {
        fundUSDC(lp, 500e6);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(metaVifi), 500e6);
        metaVifi.putFloat(500e6);
        vm.expectRevert(abi.encodeWithSelector(MetaVifi.DrawExceedsMax.selector, 600e6, 500e6));
        metaVifi.drawFloat(600e6);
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
        vm.expectRevert(MetaVifi.NotVault.selector);
        unbound.putFloat(500e6);
        vm.stopPrank();
    }

    /// @dev Mirrors the putFloat case for drawFloat: an unbound core refuses the draw
    /// gate before it ever reaches the maxDraw check.
    function test_drawFloat_revertsIfStrategyNotBound() public {
        MetaVifi unbound = _deployCore();
        vm.prank(lp);
        vm.expectRevert(MetaVifi.NotVault.selector);
        unbound.drawFloat(0);
    }

    /// @dev Once bound to lp, a different address — including one that holds and has
    /// approved real USDC — must still be rejected. This is the test that would catch a
    /// gate checking "is msg.sender nonzero" instead of "is msg.sender the bound strategy".
    function test_putFloat_revertsIfCallerNotStrategy() public {
        fundUSDC(issuer, 500e6);
        vm.startPrank(issuer);
        IERC20(Addresses.USDC).approve(address(metaVifi), 500e6);
        vm.expectRevert(MetaVifi.NotVault.selector);
        metaVifi.putFloat(500e6);
        vm.stopPrank();
    }

    /// @dev Same as above for drawFloat, seeded with real float from the bound strategy
    /// first, so the only thing under test is the caller check, not an empty float.
    function test_drawFloat_revertsIfCallerNotStrategy() public {
        fundUSDC(lp, 500e6);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(metaVifi), 500e6);
        metaVifi.putFloat(500e6);
        vm.stopPrank();

        vm.prank(issuer);
        vm.expectRevert(MetaVifi.NotVault.selector);
        metaVifi.drawFloat(100e6);
    }

    /// @dev setUp already bound floatStrategy to lp once; a second bind, even to a
    /// different address and even from the deployer itself, must be refused.
    function test_setFloatStrategy_revertsIfAlreadyBound() public {
        vm.expectRevert(MetaVifi.VaultAlreadySet.selector);
        metaVifi.setVault(makeAddr("otherStrategy"));
    }

    /// @dev Only the address that deployed the core (this test contract, via setUp's
    /// `new MetaVifi(...)`) may bind the strategy — not an arbitrary caller.
    function test_setFloatStrategy_revertsForAnUnappointedCaller() public {
        MetaVifi unbound = _deployCore();
        vm.prank(lp);
        vm.expectRevert(abi.encodeWithSelector(MetaVifi.NotAuthorized.selector, lp, MetaVifi.setVault.selector));
        unbound.setVault(lp);
    }

    /// @dev Binding to the zero address would leave floatStrategy indistinguishable from
    /// "never bound", permanently disabling the float — worth a guard because, unlike an
    /// address(this) default, this address is operator-supplied.
    function test_setFloatStrategy_revertsOnZeroAddress() public {
        MetaVifi unbound = _deployCore();
        vm.expectRevert(MetaVifi.ZeroVault.selector);
        unbound.setVault(address(0));
    }
}

/// @notice Canon's `A^res_U`: the reservation that makes `epochs[E].paid` bind the core.
contract FloatReservationTest is ForkFixture {
    MetaVifi internal metaVifi;

    function setUp() public override {
        super.setUp();
        metaVifi = _deployGovernedCore(RR_MAX);
        metaVifi.setVault(lp);
        fundUSDC(lp, 1_000e6);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(metaVifi), type(uint256).max);
        metaVifi.putFloat(1_000e6);
        vm.stopPrank();
    }

    /// @dev Ceiling-shaped, not an amount: a short float answers with less rather than
    /// reverting, because a short float is the ordinary case the delay rule exists for.
    function test_reserveFloat_isACeilingAndNotAnAmount() public {
        vm.prank(lp);
        assertEq(metaVifi.reserveFloat(400e6), 400e6, "a reachable ceiling reserves in full");
        assertEq(metaVifi.aResU(), 400e6, "the reservation is recorded");

        vm.prank(lp);
        assertEq(metaVifi.reserveFloat(5_000e6), 600e6, "an unreachable ceiling reserves what is there");
        assertEq(metaVifi.aResU(), 1_000e6, "and the float is now fully spoken for");

        vm.prank(lp);
        assertEq(metaVifi.reserveFloat(1e6), 0, "nothing left answers zero rather than reverting");
    }

    function test_reserveFloat_isVaultOnly() public {
        vm.prank(address(0xBEEF));
        vm.expectRevert(MetaVifi.NotVault.selector);
        metaVifi.reserveFloat(1e6);
    }

    /// @dev THE ASYMMETRY, and the reason the whole mechanism exists. A uniform bound would
    /// compile and pass most of this file; this is the assertion it would fail.
    function test_reservedFloatIsInvisibleToANonVaultConsumer() public {
        vm.prank(lp);
        metaVifi.reserveFloat(800e6);

        assertEq(metaVifi.aU(), 1_000e6, "the dollars have not moved");
        assertEq(metaVifi.deployableFloat(), 200e6, "but only the unreserved slice is deployable");

        // The two ceilings have genuinely diverged, which is the property a uniform bound would
        // destroy: `maxDraw()` is still the whole float because the reserve is FOR the vault,
        // while everything else sees only what is free. The airlock's own refusal against a
        // registered currency is in `Airlock.t.sol`, where the genesis machinery already lives.
        assertEq(metaVifi.maxDraw(), 1_000e6, "the vault's ceiling is still the whole float");
        assertLt(metaVifi.deployableFloat(), metaVifi.maxDraw(), "every other ceiling is lower");
    }

    /// @dev And the other half: `drawFloat` alone may reach into the reserve, because the
    /// reserve is for it. Collecting releases what it collected against.
    function test_drawFloat_reachesTheReserveAndReleasesIt() public {
        vm.prank(lp);
        metaVifi.reserveFloat(800e6);

        vm.prank(lp);
        metaVifi.drawFloat(500e6);

        assertEq(metaVifi.aU(), 500e6, "the float fell by the draw");
        assertEq(metaVifi.aResU(), 300e6, "and the reservation fell with it");
        assertEq(metaVifi.deployableFloat(), 200e6, "leaving the unreserved slice untouched");
    }

    /// @dev A draw larger than the reservation is legitimate when the float is long, and the
    /// release must floor at zero rather than underflow on that ordinary case.
    function test_drawFloat_largerThanTheReservationDoesNotUnderflow() public {
        vm.prank(lp);
        metaVifi.reserveFloat(100e6);

        vm.prank(lp);
        metaVifi.drawFloat(400e6);

        assertEq(metaVifi.aResU(), 0, "the reservation is emptied, not wrapped");
        assertEq(metaVifi.aU(), 600e6, "and the float fell by the whole draw");
    }

    /// @dev `accrueManagerFee` is `onlyVault` but is NOT the collection, so a fee queues behind
    /// committed cash like every other non-collection consumer.
    function test_managerFee_cannotBePaidOutOfCommittedCash() public {
        vm.prank(lp);
        metaVifi.reserveFloat(900e6);

        vm.prank(lp);
        vm.expectRevert(abi.encodeWithSelector(MetaVifi.FeeExceedsFloat.selector, uint256(200e6), uint256(100e6)));
        metaVifi.accrueManagerFee(200e6);

        vm.prank(lp);
        metaVifi.accrueManagerFee(100e6);
        assertEq(metaVifi.tU(), 100e6, "the unreserved slice still pays");
    }

    function testFuzz_deployableFloat_neverExceedsTheFloat(uint256 ceiling) public {
        ceiling = bound(ceiling, 0, 2_000e6);
        vm.prank(lp);
        metaVifi.reserveFloat(ceiling);
        assertLe(metaVifi.aResU(), metaVifi.aU(), "the reservation never exceeds the float");
        assertEq(metaVifi.deployableFloat(), metaVifi.aU() - metaVifi.aResU(), "and the view agrees");
    }
}
