// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {GasScriptedVenue} from "test/utils/GasScriptedVenue.sol";
import {SilentVenueWriteDownBase, IKeeperWriteDown} from "test/SilentVenueWriteDown.t.sol";
import {IForceDelistDoor} from "test/AYCForceDelist.t.sol";
import {BackingBound} from "test/BackingBound.sol";
import {Addresses} from "src/utils/Addresses.sol";

/// @notice The recovery door, written as an interface so that the suite compiles against the code before it
interface IRecoveryDoor {
    function recoverRetiredVenue(address venue) external returns (uint256 redeemed, uint256 claimed);
}

/// @notice The Curator's door for a retired or force-delisted venue: it redeems what the adapter holds, claims the
/// stored written-off amount once into the pending gain that the next mark books, and never goes through
/// `listAdapter`
contract AYCRecoverRetiredTest is SilentVenueWriteDownBase {
    event AdapterRecovered(address indexed adapter, uint256 redeemed, uint256 claimed);

    uint256 internal constant DEPOSIT = 20_000e6;
    bytes4 internal constant NOT_AUTHORIZED = bytes4(keccak256("NotAuthorized(address,bytes4)"));
    bytes4 internal constant NOT_RETIRED = bytes4(keccak256("AYC__NotRetired(address)"));

    IRecoveryDoor internal door;
    IForceDelistDoor internal delistDoor;
    uint256 internal owed;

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
        owed = IKeeperWriteDown(address(meta)).writtenDown(address(venue));
        delistDoor.forceDelistAdapter(address(venue));
        assertEq(delistDoor.writtenOff(address(venue)), owed, "fixture: the written-off amount is stored");
        assertGt(owed, 0);
        venue.scriptReads(GasScriptedVenue.Mode.Honest, 0);
    }

    /// @dev The fixture has one currency, so the bound is read over it alone
    function _assertBackingCoversTheCurrency(string memory when) internal view {
        bytes32[] memory ids = new bytes32[](1);
        ids[0] = idA;
        assertLe(BackingBound.mU(meta, ids), BackingBound.valueAum(meta), when);
    }

    function _escrow() internal view returns (uint256) {
        return meta.currency(idA).sU;
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                   The stored amount, once                  */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The recovery credits nothing: the claim joins the pending gain, and the next mark books it once
    function test_recover_claimsTheStoredAmountIntoThePendingGainAndCreditsNothing() public {
        _retireAWrittenOffVenue();
        uint256 floatBefore = meta.aU();
        uint256 escrowBefore = _escrow();
        uint256 idleBefore = _idle();
        assertEq(meta.pendingGain(), 0, "fixture: nothing is pending");

        vm.expectEmit(true, false, false, true, address(meta));
        emit AdapterRecovered(address(venue), DEPOSIT, owed);
        (uint256 redeemed, uint256 claimed) = door.recoverRetiredVenue(address(venue));

        assertEq(redeemed, DEPOSIT, "the adapter's USDC came back");
        assertEq(claimed, owed, "exactly the stored amount is claimed");
        assertEq(meta.pendingGain(), owed, "and waits in the pending gain");
        assertEq(_escrow(), escrowBefore, "the recovery credits no currency");
        assertEq(meta.aU(), floatBefore, "the float is not credited");
        assertEq(_idle() - idleBefore, DEPOSIT, "the USDC is idle");
        assertEq(delistDoor.writtenOff(address(venue)), 0, "and the amount is spent");
        _assertBackingCoversTheCurrency("after the recovery");

        // The next mark books the claim against the slack it finds, once.
        assertEq(keeper.markYield(), owed, "the mark books the whole claim");
        assertEq(_escrow() - escrowBefore, owed, "to the currency's headroom");
        assertEq(meta.pendingGain(), 0, "and the pending gain is spent");
        assertEq(meta.aU(), floatBefore, "the float is still not credited");
        _assertBackingCoversTheCurrency("after the mark");

        // A second call finds nothing left in the adapter, and claims nothing.
        (redeemed, claimed) = door.recoverRetiredVenue(address(venue));
        assertEq(claimed, 0, "a second recovery claims nothing");
        assertEq(meta.pendingGain(), 0);
        assertEq(keeper.markYield(), 0, "and the claim does not book twice");
        assertEq(_escrow() - escrowBefore, owed, "the escrow did not move again");
    }

    /// @dev USDC sent to the dead vault after the amount is spent comes back as idle USDC and claims nothing
    function test_recover_aDonationAfterTheRecoveryClaimsNothing() public {
        _retireAWrittenOffVenue();
        door.recoverRetiredVenue(address(venue));
        uint256 escrowBefore = _escrow();
        uint256 idleBefore = _idle();
        uint256 pendingBefore = meta.pendingGain();

        fundUSDC(address(venue), 777e6);
        (uint256 redeemed, uint256 claimed) = door.recoverRetiredVenue(address(venue));

        assertEq(redeemed, 777e6);
        assertEq(claimed, 0, "no stored amount is left to claim against");
        assertEq(meta.pendingGain(), pendingBefore, "the pending gain did not move");
        assertEq(_escrow(), escrowBefore, "the escrow did not move");
        assertEq(_idle() - idleBefore, 777e6, "the donation is idle USDC");
    }

    /// @dev A donation made before the recovery cannot claim more than the stored amount: the kept principal does not
    /// widen what the venue can pay back, and the mark books no more than the claim
    function test_recover_aDonationBeforeTheRecoveryCannotClaimMoreThanTheStoredAmount() public {
        _retireAWrittenOffVenue();
        uint256 escrowBefore = _escrow();
        fundUSDC(address(venue), IERC20(Addresses.USDC).balanceOf(address(venue)) + 5_000e6);

        (uint256 redeemed, uint256 claimed) = door.recoverRetiredVenue(address(venue));

        assertEq(redeemed, DEPOSIT + 5_000e6);
        assertEq(claimed, owed, "the gift above the stored amount is not claimed");
        assertEq(meta.pendingGain(), owed);
        assertEq(delistDoor.writtenOff(address(venue)), 0);
        assertEq(keeper.markYield(), owed, "the mark books the claim and no more");
        assertEq(_escrow() - escrowBefore, owed);
    }

    /// @dev A part of the stored amount comes back first, and a second recovery claims only the rest
    function test_recover_aPartialPaymentClaimsWhatCameBackAndASecondOneClaimsTheRest() public {
        _retireAWrittenOffVenue();
        venue.lose(DEPOSIT / 4);
        uint256 escrowBefore = _escrow();

        (uint256 redeemed, uint256 claimed) = door.recoverRetiredVenue(address(venue));

        assertEq(redeemed, DEPOSIT - DEPOSIT / 4);
        assertEq(claimed, redeemed, "what came back is claimed");
        assertEq(delistDoor.writtenOff(address(venue)), owed - claimed, "and the rest stays owed");
        assertEq(meta.pendingGain(), claimed);
        assertEq(_escrow(), escrowBefore, "nothing is credited yet");

        fundUSDC(address(venue), DEPOSIT / 4);
        (, uint256 second) = door.recoverRetiredVenue(address(venue));
        assertEq(second, DEPOSIT / 4, "the second recovery claims only the remainder");
        assertEq(delistDoor.writtenOff(address(venue)), 0);
        assertEq(meta.pendingGain(), owed, "the claims add up to the stored amount");

        assertEq(keeper.markYield(), owed, "one mark books both claims");
        assertEq(_escrow() - escrowBefore, owed);
    }

    /// @dev A retired adapter is outside the registry, so no mark books value that appears in it
    function test_recover_aMarkBooksNothingForARetiredVenue() public {
        _retireAWrittenOffVenue();
        uint256 escrowBefore = _escrow();

        fundUSDC(address(venue), IERC20(Addresses.USDC).balanceOf(address(venue)) + 3_000e6);

        assertEq(keeper.markYield(), 0, "the mark books no gain for it");
        assertEq(_escrow(), escrowBefore);
        assertEq(delistDoor.writtenOff(address(venue)), owed, "and leaves the stored amount alone");
    }

    /// @dev A mark that comes before the recovery changes nothing: recovering and then marking leaves the same books
    /// as marking, recovering and marking
    function test_recover_theMarkAfterARecoveryEndsAtTheSameBooksWhicheverMarkCameFirst() public {
        _retireAWrittenOffVenue();
        uint256 snapshot = vm.snapshotState();
        uint256 escrowBefore = _escrow();

        door.recoverRetiredVenue(address(venue));
        keeper.markYield();
        (uint256 floatA, uint256 escrowA, uint256 idleA, uint256 owedA, uint256 pendingA) =
            (meta.aU(), _escrow(), _idle(), delistDoor.writtenOff(address(venue)), meta.pendingGain());
        assertEq(escrowA - escrowBefore, owed, "fixture: the claim booked");
        assertTrue(vm.revertToState(snapshot));

        keeper.markYield();
        door.recoverRetiredVenue(address(venue));
        keeper.markYield();

        assertEq(meta.aU(), floatA, "the float");
        assertEq(_escrow(), escrowA, "the escrow");
        assertEq(_idle(), idleA, "idle USDC");
        assertEq(delistDoor.writtenOff(address(venue)), owedA, "the stored amount");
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
        vm.prank(stranger);
        vm.expectRevert(abi.encodeWithSelector(NOT_AUTHORIZED, stranger, IRecoveryDoor.recoverRetiredVenue.selector));
        door.recoverRetiredVenue(address(venue));
        assertEq(delistDoor.writtenOff(address(venue)), owed);
    }

    /// @dev A venue that still refuses to answer makes the call revert, so it can be tried again later
    function test_recover_revertsWhileTheAdapterRefusesAndSucceedsLater() public {
        _retireAWrittenOffVenue();
        venue.script(bytes4(keccak256("valuationInUSDC()")), GasScriptedVenue.Mode.Revert, 0);
        vm.expectRevert();
        door.recoverRetiredVenue(address(venue));
        assertEq(delistDoor.writtenOff(address(venue)), owed, "nothing booked");

        venue.script(bytes4(keccak256("valuationInUSDC()")), GasScriptedVenue.Mode.Honest, 0);
        (, uint256 claimed) = door.recoverRetiredVenue(address(venue));
        assertEq(claimed, owed);
    }

    /// @dev Bounded over what comes back: the claim is at most what the adapter paid and at most what was owed, the
    /// amount owed falls by exactly the claim, and the next mark books no more than the claim
    /// forge-config: default.fuzz.runs = 256
    /// forge-config: pr.fuzz.runs = 256
    /// forge-config: ci.fuzz.runs = 256
    function test_fuzz_recover_neverClaimsMoreThanWasPaidOrOwed(uint256 lostSeed, uint256 giftSeed) public {
        _retireAWrittenOffVenue();
        venue.lose(bound(lostSeed, 0, DEPOSIT));
        fundUSDC(address(venue), IERC20(Addresses.USDC).balanceOf(address(venue)) + bound(giftSeed, 0, 10_000e6));

        (uint256 redeemed, uint256 claimed) = door.recoverRetiredVenue(address(venue));

        assertLe(claimed, redeemed, "no more than was paid");
        assertLe(claimed, owed, "no more than was owed");
        assertEq(delistDoor.writtenOff(address(venue)), owed - claimed, "the amount fell by the claim");
        assertEq(meta.pendingGain(), claimed, "and the claim is pending");
        assertLe(keeper.markYield(), claimed, "the mark books no more than the claim");
        _assertBackingCoversTheCurrency("after the mark");
    }
}
