// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ForkFixture} from "./ForkFixture.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ViFiLens} from "src/ViFiLens.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IManagerFees} from "src/interfaces/core/IManagerFees.sol";
import {ICustodian} from "src/interfaces/core/ICustodian.sol";
import {Errors} from "src/utils/Errors.sol";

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
    /// before setVault has ever been called.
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
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__DrawExceedsMax.selector, 600e6, 500e6));
        metaVifi.drawFloat(600e6);
        vm.stopPrank();
    }

    /// @dev Before setVault is ever called, vault is the zero address,
    /// so no real caller (never address(0) here) can pass the gate. Guards against a
    /// version that lets putFloat through until a vault happens to be bound.
    function test_putFloat_revertsIfVaultNotBound() public {
        MetaVifi unbound = _deployCore();
        fundUSDC(lp, 500e6);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(unbound), 500e6);
        vm.expectRevert(Errors.Core__NotVault.selector);
        unbound.putFloat(500e6);
        vm.stopPrank();
    }

    /// @dev Mirrors the putFloat case for drawFloat: an unbound core refuses the draw
    /// gate before it ever reaches the maxDraw check.
    function test_drawFloat_revertsIfStrategyNotBound() public {
        MetaVifi unbound = _deployCore();
        vm.prank(lp);
        vm.expectRevert(Errors.Core__NotVault.selector);
        unbound.drawFloat(0);
    }

    /// @dev Once bound to lp, a different address — including one that holds and has
    /// approved real USDC — must still be rejected. This is the test that would catch a
    /// gate checking "is msg.sender nonzero" instead of "is msg.sender the bound strategy".
    function test_putFloat_revertsIfCallerNotStrategy() public {
        fundUSDC(issuer, 500e6);
        vm.startPrank(issuer);
        IERC20(Addresses.USDC).approve(address(metaVifi), 500e6);
        vm.expectRevert(Errors.Core__NotVault.selector);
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
        vm.expectRevert(Errors.Core__NotVault.selector);
        metaVifi.drawFloat(100e6);
    }

    /// @dev setUp already bound the vault to lp once; a second bind, even to a
    /// different address and even from the deployer itself, must be refused.
    function test_setVault_revertsIfAlreadyBound() public {
        vm.expectRevert(Errors.Core__VaultAlreadySet.selector);
        metaVifi.setVault(makeAddr("otherVault"));
    }

    /// @dev Only the address that deployed the core (this test contract, via setUp's
    /// `new MetaVifi(...)`) may bind vifiUSDC — not an arbitrary caller.
    function test_setVault_revertsForAnUnappointedCaller() public {
        MetaVifi unbound = _deployCore();
        vm.prank(lp);
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__NotAuthorized.selector, lp, MetaVifi.setVault.selector));
        unbound.setVault(lp);
    }

    /// @dev Binding to the zero address would leave vault indistinguishable from
    /// "never bound", permanently disabling the float — worth a guard because, unlike an
    /// address(this) default, this address is operator-supplied.
    function test_setVault_revertsOnZeroAddress() public {
        MetaVifi unbound = _deployCore();
        vm.expectRevert(Errors.Core__ZeroVault.selector);
        unbound.setVault(address(0));
    }
}

/// @notice Canon's `A^res_U`: the reservation that makes `epochs[E].paid` bind the core.
contract FloatReservationTest is ForkFixture {
    MetaVifi internal metaVifi;
    ViFiLens internal lens;

    function setUp() public override {
        super.setUp();
        metaVifi = _deployGovernedCore(RR_MAX);
        lens = new ViFiLens(metaVifi);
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
        vm.expectRevert(Errors.Core__NotVault.selector);
        metaVifi.reserveFloat(1e6);
    }

    /// @dev THE ASYMMETRY, and the reason the whole mechanism exists. A uniform bound would
    /// compile and pass most of this file; this is the assertion it would fail.
    function test_reservedFloatIsInvisibleToANonVaultConsumer() public {
        vm.prank(lp);
        metaVifi.reserveFloat(800e6);

        assertEq(metaVifi.aU(), 1_000e6, "the dollars have not moved");
        assertEq(lens.unreservedFloat(), 200e6, "but only the unreserved slice is free");

        // The two ceilings have genuinely diverged, which is the property a uniform bound would
        // destroy: `maxDraw()` is still the whole float because the reserve is FOR the vault,
        // while everything else sees only what is free. The airlock's own refusal against a
        // registered currency is in `Airlock.t.sol`, where the genesis machinery already lives.
        assertEq(metaVifi.maxDraw(), 1_000e6, "the vault's ceiling is still the whole float");
        assertLt(lens.unreservedFloat(), metaVifi.maxDraw(), "every other ceiling is lower");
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
        assertEq(lens.unreservedFloat(), 200e6, "leaving the unreserved slice untouched");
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
    /// committed cash like every other non-collection consumer. Ceiling-shaped: it
    /// books what the unreserved float covers and returns it, and the vault keeps the rest pending.
    function test_managerFee_cannotBePaidOutOfCommittedCash() public {
        vm.prank(lp);
        metaVifi.reserveFloat(900e6);

        vm.prank(lp);
        uint256 booked = metaVifi.accrueManagerFee(200e6);

        assertEq(booked, 100e6, "only the unreserved slice was booked");
        assertEq(metaVifi.tU(), 100e6, "the purse took exactly that");
        assertEq(metaVifi.aU(), metaVifi.aResU(), "and the reservation is untouched");

        vm.prank(lp);
        assertEq(metaVifi.accrueManagerFee(1), 0, "with no free float, nothing books and nothing reverts");
    }

    /// @dev The draw names the whole debit and the reservation it released, so the float and the reservation can be
    /// rebuilt from the log. A draw above the reservation releases only what the reservation held.
    function test_drawFloat_emitsTheDrawAndTheReservationItReleased() public {
        vm.prank(lp);
        metaVifi.reserveFloat(100e6);

        vm.expectEmit(address(metaVifi));
        emit ICustodian.FloatDrawn(400e6, 0, 400e6, 100e6);
        vm.prank(lp);
        metaVifi.drawFloat(400e6);

        vm.prank(lp);
        metaVifi.reserveFloat(500e6);
        vm.expectEmit(address(metaVifi));
        emit ICustodian.FloatDrawn(200e6, 0, 200e6, 200e6);
        vm.prank(lp);
        metaVifi.drawFloat(200e6);
    }

    /// @dev A release moves no dollar: the reservation falls and the float stays whole.
    function test_releaseFloat_emitsTheReleaseAndMovesNoUsdc() public {
        vm.prank(lp);
        metaVifi.reserveFloat(400e6);

        vm.expectEmit(address(metaVifi));
        emit ICustodian.FloatReleased(150e6);
        vm.prank(lp);
        metaVifi.releaseFloat(150e6);

        assertEq(metaVifi.aResU(), 250e6, "the reservation fell by the release");
        assertEq(metaVifi.aU(), 1_000e6, "and the float did not move");
    }

    function test_releaseFloat_isVaultOnly() public {
        vm.prank(address(0xBEEF));
        vm.expectRevert(Errors.Core__NotVault.selector);
        metaVifi.releaseFloat(1);
    }

    /// @dev The event carries what was booked and not what was asked: a short free float books less, and a long one
    /// books the whole ask.
    function test_accrueManagerFee_emitsWhatItBooked() public {
        vm.prank(lp);
        metaVifi.reserveFloat(900e6);

        vm.expectEmit(address(metaVifi));
        emit ICustodian.ManagerFeeAccrued(50e6);
        vm.prank(lp);
        metaVifi.accrueManagerFee(50e6);

        vm.expectEmit(address(metaVifi));
        emit ICustodian.ManagerFeeAccrued(50e6);
        vm.prank(lp);
        metaVifi.accrueManagerFee(200e6);

        vm.expectEmit(address(metaVifi));
        emit ICustodian.ManagerFeeAccrued(0);
        vm.prank(lp);
        metaVifi.accrueManagerFee(1);
    }

    function testFuzz_unreservedFloat_neverExceedsTheFloat(uint256 ceiling) public {
        ceiling = bound(ceiling, 0, 2_000e6);
        vm.prank(lp);
        metaVifi.reserveFloat(ceiling);
        assertLe(metaVifi.aResU(), metaVifi.aU(), "the reservation never exceeds the float");
        assertEq(lens.unreservedFloat(), metaVifi.aU() - metaVifi.aResU(), "and the view agrees");
    }
}

/// @notice Canon's OQ-4 buffer floor, or the half of it the chain owns.
/// @dev NO CURRENCIES ARE REGISTERED HERE AND THAT IS THE POINT. With an empty registry
/// `navL()` is exactly `aU`, so the floor is a number this file can predict without rebuilding
/// the genesis marks. `Airlock.t.sol` and `Genesis.t.sol` carry the cases where the floor has to
/// be read off a real NAV, because that is where the currencies already exist.
contract BufferFloorTest is ForkFixture {
    MetaVifi internal metaVifi;
    ViFiLens internal lens;

    function setUp() public override {
        super.setUp();
        metaVifi = _deployGovernedCore(RR_MAX);
        lens = new ViFiLens(metaVifi);
        metaVifi.setVault(lp);
        fundUSDC(lp, 10_000e6);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(metaVifi), type(uint256).max);
        metaVifi.putFloat(1_000e6);
        vm.stopPrank();
    }

    function test_bufferFloor_isOnePercentOfNav() public view {
        assertEq(metaVifi.navL(), 1_000e6, "an empty registry makes NAV the float exactly");
        assertEq(lens.bufferFloor(), 10e6, "and the floor is 1% of it");
        assertEq(metaVifi.deployableFloat(), 990e6, "so a deployment may take everything above it");
    }

    /// @dev IT TRACKS NAV RATHER THAN THE FLOAT. A float-keyed floor would be indistinguishable
    /// here while an empty registry makes the two equal, which is why the fixtures that matter
    /// for this distinction are the ones with currencies in them.
    function test_bufferFloor_movesWithNav() public {
        vm.prank(lp);
        metaVifi.putFloat(4_000e6);

        assertEq(metaVifi.navL(), 5_000e6, "NAV grew with the deposit");
        assertEq(lens.bufferFloor(), 50e6, "and the floor grew with NAV");
        assertEq(metaVifi.deployableFloat(), 4_950e6, "deployable is NAV less the floor");
    }

    /// @dev A float under its own floor is ORDINARY, not an error: `drawFloat` is supposed to be
    /// able to empty the float, so "nothing may deploy right now" has to be an answer rather than
    /// a revert. This is the assertion a bare subtraction would fail by panicking.
    function test_deployableFloat_saturatesUnderTheFloorRatherThanReverting() public {
        vm.prank(lp);
        metaVifi.reserveFloat(995e6);

        assertEq(lens.unreservedFloat(), 5e6, "less is free than the floor requires");
        assertGt(lens.bufferFloor(), lens.unreservedFloat(), "the floor is genuinely above it");
        assertEq(metaVifi.deployableFloat(), 0, "so nothing is deployable, and nothing reverts");
    }

    /// @dev THE DIRECTION THAT MATTERS. The floor exists to keep the redemption promise
    /// deliverable; if it bound `maxDraw()` it would use the guarantee to block the thing it
    /// guarantees. A redeemer takes the whole float, floor included.
    function test_bufferFloor_doesNotBindTheRedemptionPath() public {
        assertEq(metaVifi.maxDraw(), 1_000e6, "the vault's ceiling is the whole float, floor included");

        vm.prank(lp);
        metaVifi.drawFloat(1_000e6);

        assertEq(metaVifi.aU(), 0, "and the redemption path can empty it");
        assertEq(metaVifi.deployableFloat(), 0, "leaving nothing deployable, which is the point");
    }

    /// @dev Fees and friction are not deployments. Bricking a swap's friction booking because the
    /// float sat near its floor would be a liveness bug bought for nothing, so both bound on
    /// `unreservedFloat()` and reach past the floor by design.
    function test_bufferFloor_doesNotBindFeesOrFriction() public {
        vm.prank(lp);
        metaVifi.accrueManagerFee(995e6);

        assertEq(metaVifi.tU(), 995e6, "the fee was booked through the floor");
        assertEq(metaVifi.aU(), 5e6, "and the float is now under it");
    }

    /// @dev The guarantee stated as the property rather than as a number: whatever is reserved, a
    /// deployment never leaves the unreserved float below the floor. The `> 0` guard is the
    /// saturating case above, where the floor is unreachable and deployable is correctly zero.
    function testFuzz_deployableFloat_neverLeavesLessThanTheFloor(uint256 ceiling) public {
        ceiling = bound(ceiling, 0, 2_000e6);
        vm.prank(lp);
        metaVifi.reserveFloat(ceiling);

        uint256 deployable = metaVifi.deployableFloat();
        if (deployable > 0) {
            assertGe(lens.unreservedFloat() - deployable, lens.bufferFloor(), "the floor survives any deployment");
        }
        assertLe(deployable, lens.unreservedFloat(), "and deployable never exceeds what is free");
    }
}

/// @notice The Owner collects the manager purse `T_U`, and nothing else moves.
contract ManagerPurseTest is ForkFixture {
    MetaVifi internal metaVifi;

    function setUp() public override {
        super.setUp();
        metaVifi = _deployGovernedCore(RR_MAX);
        metaVifi.setVault(lp);
        fundUSDC(lp, 1_000e6);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(metaVifi), 1_000e6);
        metaVifi.putFloat(1_000e6);
        metaVifi.accrueManagerFee(100e6);
        vm.stopPrank();
    }

    /// @dev This contract holds every role, so it is the Owner here.
    function test_collectManagerFee_paysTheOwnerAndEmptiesThePurse() public {
        uint256 before = IERC20(Addresses.USDC).balanceOf(address(this));
        vm.expectEmit(address(metaVifi));
        emit IManagerFees.ManagerFeeCollected(address(this), 100e6, 0);
        metaVifi.collectManagerFee(address(this), 100e6);

        assertEq(metaVifi.tU(), 0, "the purse is empty");
        assertEq(IERC20(Addresses.USDC).balanceOf(address(this)) - before, 100e6, "the Owner was paid");
    }

    /// @dev `M_U` falls by exactly what leaves: the float and the reservation stay where they were.
    function test_collectManagerFee_movesOnlyThePurse() public {
        vm.prank(lp);
        metaVifi.reserveFloat(200e6);
        uint256 aU = metaVifi.aU();
        uint256 aResU = metaVifi.aResU();

        metaVifi.collectManagerFee(address(this), 40e6);

        assertEq(metaVifi.tU(), 60e6, "the purse fell by the collection");
        assertEq(metaVifi.aU(), aU, "the float did not move");
        assertEq(metaVifi.aResU(), aResU, "the reservation did not move");
    }

    /// @dev `to` says where the dollars land, not who may collect: the caller is paid nothing.
    function test_collectManagerFee_paysTheNamedRecipient() public {
        address treasury = makeAddr("treasury");
        uint256 before = IERC20(Addresses.USDC).balanceOf(address(this));
        vm.expectEmit(address(metaVifi));
        emit IManagerFees.ManagerFeeCollected(treasury, 100e6, 0);
        metaVifi.collectManagerFee(treasury, 100e6);

        assertEq(IERC20(Addresses.USDC).balanceOf(treasury), 100e6, "the named recipient was paid");
        assertEq(IERC20(Addresses.USDC).balanceOf(address(this)), before, "and the caller was not");
    }

    /// @dev THE REASON `to` EXISTS. Relayed through `VifiGovernance.execute`, the core sees
    /// `msg.sender == address(governance)`, which `canCall` admits mid-`execute`. Paying the caller
    /// would strand the purse in the manager; the named recipient is paid instead.
    function test_collectManagerFee_relayedThroughExecutePaysTheRecipientNotTheManager() public {
        governance.execute(address(metaVifi), abi.encodeCall(MetaVifi.collectManagerFee, (address(this), 100e6)));

        assertEq(metaVifi.tU(), 0, "the purse is empty");
        assertEq(IERC20(Addresses.USDC).balanceOf(address(governance)), 0, "nothing landed in the manager");
    }

    function test_collectManagerFee_refusesAZeroRecipient() public {
        vm.expectRevert(Errors.Core__ZeroRecipient.selector);
        metaVifi.collectManagerFee(address(0), 1e6);
    }

    function test_collectManagerFee_refusesMoreThanThePurse() public {
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__FeeExceedsPurse.selector, uint256(101e6), uint256(100e6)));
        metaVifi.collectManagerFee(address(this), 101e6);
    }

    /// @dev Naming itself as the recipient gets a non-Owner nowhere: the gate runs first.
    function test_collectManagerFee_refusesANonOwner() public {
        vm.prank(lp);
        vm.expectRevert(
            abi.encodeWithSelector(Errors.Core__NotAuthorized.selector, lp, MetaVifi.collectManagerFee.selector)
        );
        metaVifi.collectManagerFee(lp, 1e6);
    }

    /// @dev Only the Owner can collect, so the Guardian's pause does not hold it: the purse is collectable under a
    /// global pause, and the vault's own entries carry the stop on what users do.
    /// @dev Killed by: the global pause gate put back on `collectManagerFee`.
    function test_collectManagerFee_runsWhilePaused() public {
        metaVifi.pause(true, bytes32(0), 1 days);
        assertTrue(_isPausedGlobal(metaVifi), "not vacuous: the protocol is stopped");

        uint256 before = IERC20(Addresses.USDC).balanceOf(address(this));
        metaVifi.collectManagerFee(address(this), 1e6);

        assertEq(IERC20(Addresses.USDC).balanceOf(address(this)) - before, 1e6, "the Owner was paid inside the pause");
        assertEq(metaVifi.tU(), 100e6 - 1e6, "and the purse fell by it");
    }
}
