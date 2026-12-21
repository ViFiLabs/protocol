// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {GasScriptedVenue} from "test/utils/GasScriptedVenue.sol";
import {SilentVenueWriteDownBase, IKeeperWriteDown} from "test/SilentVenueWriteDown.t.sol";
import {IForceDelistDoor} from "test/AYCForceDelist.t.sol";
import {BackingBound} from "test/BackingBound.sol";
import {Addresses} from "script/helpers/Addresses.sol";

/// @notice The recovery door, written as an interface so that the suite compiles against the code before it
interface IRecoveryDoor {
    function recoverRetiredVenue(address venue) external returns (uint256 redeemed);
}

/// @notice The Curator's door for a retired or force-delisted venue: it redeems what the adapter holds into the core
/// as slack, books nothing, and never goes through `listAdapter`
contract AYCRecoverRetiredTest is SilentVenueWriteDownBase {
    event AdapterRecovered(address indexed adapter, uint256 redeemed);

    uint256 internal constant DEPOSIT = 20_000e6;
    bytes4 internal constant NOT_AUTHORIZED = bytes4(keccak256("Core__NotAuthorized(address,bytes4)"));
    bytes4 internal constant NOT_RETIRED = bytes4(keccak256("AYC__NotRetired(address)"));

    IRecoveryDoor internal door;
    IForceDelistDoor internal delistDoor;

    /// @dev A silent venue that held DEPOSIT, written down to zero and force-delisted. Its adapter still holds the
    /// USDC, which a Curator recovery can redeem once the venue answers again
    function _retireAWrittenOffVenue() internal {
        door = IRecoveryDoor(address(meta));
        delistDoor = IForceDelistDoor(address(meta));
        _fillFloat(GENESIS_FLOAT);
        idA = _createCurrency("NGN", PROVISION);
        meta.deployIdle(address(venue), DEPOSIT);
        venue.scriptReads(GasScriptedVenue.Mode.Revert, 0);
        keeper.markYield();
        vm.warp(vm.getBlockTimestamp() + FREEZE_FLOOR);
        IKeeperWriteDown(address(keeper)).writeDown(address(venue), 0, EVIDENCE);
        delistDoor.forceDelistAdapter(address(venue));
        venue.scriptReads(GasScriptedVenue.Mode.Honest, 0);
    }

    /// @dev The fixture has one currency, so the bound is read over it alone
    function _assertBackingCoversTheCurrency(string memory when) internal view {
        assertLe(_claims(), BackingBound.valueAum(meta), when);
    }

    function _claims() internal view returns (uint256) {
        bytes32[] memory ids = new bytes32[](1);
        ids[0] = idA;
        return BackingBound.mU(meta, ids);
    }

    /// @dev The backing the books leave unused: idle USDC plus the venues' value, less every claim
    function _slack() internal view returns (uint256) {
        return BackingBound.valueAum(meta) - _claims();
    }

    function _escrow() internal view returns (uint256) {
        return meta.currency(idA).sU;
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    The USDC lands as slack                 */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The recovery moves the adapter's USDC into the core and books nothing: the NAV, the float, the escrow and
    /// the pending gain stay, the slack grows by what came back, and no mark books it
    function test_recover_landsTheUSDCAsSlackAndBooksNothing() public {
        _retireAWrittenOffVenue();
        uint256 navBefore = meta.nav();
        uint256 floatBefore = meta.aU();
        uint256 escrowBefore = _escrow();
        uint256 idleBefore = _idle();
        uint256 slackBefore = _slack();
        assertEq(meta.pendingGain(), 0, "fixture: nothing is pending");

        vm.expectEmit(true, false, false, true, address(meta));
        emit AdapterRecovered(address(venue), DEPOSIT);
        uint256 redeemed = door.recoverRetiredVenue(address(venue));

        assertEq(redeemed, DEPOSIT, "the adapter's USDC came back");
        assertEq(_idle() - idleBefore, DEPOSIT, "the USDC is idle");
        assertEq(_slack() - slackBefore, DEPOSIT, "and it is slack");
        assertEq(meta.nav(), navBefore, "the NAV did not move");
        assertEq(meta.pendingGain(), 0, "nothing joined the pending gain");
        assertEq(_escrow(), escrowBefore, "the recovery credits no currency");
        assertEq(meta.aU(), floatBefore, "the float is not credited");
        _assertBackingCoversTheCurrency("after the recovery");

        assertEq(keeper.markYield(), 0, "no mark books it");
        assertEq(_escrow(), escrowBefore, "the escrow did not move");
        assertEq(meta.nav(), navBefore, "nor the NAV");

        assertEq(door.recoverRetiredVenue(address(venue)), 0, "a second recovery finds nothing");
        assertEq(meta.pendingGain(), 0);
    }

    /// @dev USDC sent to the dead vault after a recovery comes back as idle USDC and books nothing
    function test_recover_aDonationAfterTheRecoveryBooksNothing() public {
        _retireAWrittenOffVenue();
        door.recoverRetiredVenue(address(venue));
        uint256 escrowBefore = _escrow();
        uint256 idleBefore = _idle();
        uint256 navBefore = meta.nav();

        fundUSDC(address(venue), 777e6);
        uint256 redeemed = door.recoverRetiredVenue(address(venue));

        assertEq(redeemed, 777e6);
        assertEq(meta.pendingGain(), 0, "the pending gain did not move");
        assertEq(_escrow(), escrowBefore, "the escrow did not move");
        assertEq(meta.nav(), navBefore, "the NAV did not move");
        assertEq(_idle() - idleBefore, 777e6, "the donation is idle USDC");
    }

    /// @dev A donation made before the recovery comes back with the rest, as slack, and books nothing
    function test_recover_aDonationBeforeTheRecoveryComesBackAsSlack() public {
        _retireAWrittenOffVenue();
        uint256 escrowBefore = _escrow();
        uint256 navBefore = meta.nav();
        fundUSDC(address(venue), IERC20(Addresses.USDC).balanceOf(address(venue)) + 5_000e6);

        uint256 redeemed = door.recoverRetiredVenue(address(venue));

        assertEq(redeemed, DEPOSIT + 5_000e6);
        assertEq(meta.pendingGain(), 0);
        assertEq(keeper.markYield(), 0, "the mark books nothing");
        assertEq(_escrow(), escrowBefore);
        assertEq(meta.nav(), navBefore);
    }

    /// @dev A part of the position comes back first and a second recovery brings the rest, each as slack
    function test_recover_aPartialPaymentThenTheRestBooksNothingEitherTime() public {
        _retireAWrittenOffVenue();
        venue.lose(DEPOSIT / 4);
        uint256 escrowBefore = _escrow();
        uint256 slackBefore = _slack();

        uint256 redeemed = door.recoverRetiredVenue(address(venue));

        assertEq(redeemed, DEPOSIT - DEPOSIT / 4);
        assertEq(meta.pendingGain(), 0);
        assertEq(_escrow(), escrowBefore, "nothing is credited");
        assertEq(_slack() - slackBefore, redeemed);

        fundUSDC(address(venue), DEPOSIT / 4);
        assertEq(door.recoverRetiredVenue(address(venue)), DEPOSIT / 4, "the second recovery brings the rest");
        assertEq(meta.pendingGain(), 0);
        assertEq(keeper.markYield(), 0, "no mark books either");
        assertEq(_escrow(), escrowBefore);
    }

    /// @dev A retired adapter is outside the registry, so no mark books value that appears in it
    function test_recover_aMarkBooksNothingForARetiredVenue() public {
        _retireAWrittenOffVenue();
        uint256 escrowBefore = _escrow();

        fundUSDC(address(venue), IERC20(Addresses.USDC).balanceOf(address(venue)) + 3_000e6);

        assertEq(keeper.markYield(), 0, "the mark books no gain for it");
        assertEq(_escrow(), escrowBefore);
    }

    /// @dev A mark that comes before the recovery changes nothing: recovering and then marking leaves the same books
    /// as marking, recovering and marking
    function test_recover_theMarkAfterARecoveryEndsAtTheSameBooksWhicheverMarkCameFirst() public {
        _retireAWrittenOffVenue();
        uint256 snapshot = vm.snapshotState();

        door.recoverRetiredVenue(address(venue));
        keeper.markYield();
        (uint256 floatA, uint256 escrowA, uint256 idleA, uint256 pendingA) =
            (meta.aU(), _escrow(), _idle(), meta.pendingGain());
        assertTrue(vm.revertToState(snapshot));

        keeper.markYield();
        door.recoverRetiredVenue(address(venue));
        keeper.markYield();

        assertEq(meta.aU(), floatA, "the float");
        assertEq(_escrow(), escrowA, "the escrow");
        assertEq(_idle(), idleA, "idle USDC");
        assertEq(meta.pendingGain(), pendingA, "the pending gain");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      Who and what it takes                 */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_recover_revertsForAnAddressThatWasNeverRetired() public {
        _retireAWrittenOffVenue();
        vm.expectRevert(abi.encodeWithSelector(NOT_RETIRED, address(0xBEEF)));
        door.recoverRetiredVenue(address(0xBEEF));
    }

    function test_recover_revertsForAListedVenue() public {
        door = IRecoveryDoor(address(meta));
        _fillFloat(GENESIS_FLOAT);
        idA = _createCurrency("NGN", PROVISION);
        vm.expectRevert(abi.encodeWithSelector(NOT_RETIRED, address(venue)));
        door.recoverRetiredVenue(address(venue));
    }

    function test_recover_isCuratorOnly() public {
        _retireAWrittenOffVenue();
        address stranger = makeAddr("stranger");
        uint256 idleBefore = _idle();
        vm.prank(stranger);
        vm.expectRevert(abi.encodeWithSelector(NOT_AUTHORIZED, stranger, IRecoveryDoor.recoverRetiredVenue.selector));
        door.recoverRetiredVenue(address(venue));
        assertEq(_idle(), idleBefore, "nothing moved");
    }

    /// @dev A venue that still refuses to answer makes the call revert, so it can be tried again later
    function test_recover_revertsWhileTheAdapterRefusesAndSucceedsLater() public {
        _retireAWrittenOffVenue();
        uint256 idleBefore = _idle();
        venue.script(bytes4(keccak256("valuationInUSDC()")), GasScriptedVenue.Mode.Revert, 0);
        vm.expectRevert(bytes("GasScriptedVenue: refused"));
        door.recoverRetiredVenue(address(venue));
        assertEq(_idle(), idleBefore, "nothing moved");

        venue.script(bytes4(keccak256("valuationInUSDC()")), GasScriptedVenue.Mode.Honest, 0);
        assertEq(door.recoverRetiredVenue(address(venue)), DEPOSIT);
    }

    /// @dev Bounded over what comes back: the idle USDC grows by exactly what the adapter paid, the slack with it, and
    /// nothing is booked, whatever the loss and the gift
    /// @dev Unoptimized, 256 runs took 8.81 seconds, so the default profile is capped at 64.
    /// forge-config: default.fuzz.runs = 64
    /// forge-config: pr.fuzz.runs = 256
    /// forge-config: ci.fuzz.runs = 256
    function test_fuzz_recover_landsWhatWasPaidAsSlackAndBooksNothing(uint256 lostSeed, uint256 giftSeed) public {
        _retireAWrittenOffVenue();
        venue.lose(bound(lostSeed, 0, DEPOSIT));
        fundUSDC(address(venue), IERC20(Addresses.USDC).balanceOf(address(venue)) + bound(giftSeed, 0, 10_000e6));
        uint256 navBefore = meta.nav();
        uint256 escrowBefore = _escrow();
        uint256 idleBefore = _idle();
        uint256 slackBefore = _slack();

        uint256 redeemed = door.recoverRetiredVenue(address(venue));

        assertEq(_idle() - idleBefore, redeemed, "idle USDC grows by what was paid");
        assertEq(_slack() - slackBefore, redeemed, "and so does the slack");
        assertEq(meta.pendingGain(), 0, "nothing is pending");
        assertEq(meta.nav(), navBefore, "the NAV did not move");
        assertEq(keeper.markYield(), 0, "no mark books it");
        assertEq(_escrow(), escrowBefore);
        _assertBackingCoversTheCurrency("after the mark");
    }
}
