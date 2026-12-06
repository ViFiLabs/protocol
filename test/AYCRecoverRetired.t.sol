// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {MAX_CURATOR_DELAY} from "src/interfaces/core/IAYCRegistry.sol";
import {GasScriptedVenue} from "test/utils/GasScriptedVenue.sol";
import {SilentVenueWriteDownBase, IKeeperWriteDown} from "test/SilentVenueWriteDown.t.sol";
import {IForceDelistDoor} from "test/AYCForceDelist.t.sol";
import {BackingBound} from "test/BackingBound.sol";
import {Addresses} from "src/utils/Addresses.sol";

/// @notice The recovery door, written as an interface so that the suite compiles against the code before it
interface IRecoveryDoor {
    function recoverRetiredVenue(address venue) external returns (uint256 redeemed, uint256 booked);
}

/// @notice The Curator's door for a retired or force-delisted venue: it redeems what the adapter holds, books back
/// the stored written-off amount once, and never goes through `listAdapter`
contract AYCRecoverRetiredTest is SilentVenueWriteDownBase {
    event AdapterRecovered(address indexed adapter, uint256 redeemed, uint256 booked);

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
        vm.warp(vm.getBlockTimestamp() + MAX_CURATOR_DELAY);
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

    function test_recover_booksTheStoredAmountExactlyOnce() public {
        _retireAWrittenOffVenue();
        uint256 floatBefore = meta.aU();
        uint256 escrowBefore = _escrow();
        uint256 idleBefore = _idle();

        vm.expectEmit(true, false, false, true, address(meta));
        emit AdapterRecovered(address(venue), DEPOSIT, owed);
        (uint256 redeemed, uint256 booked) = door.recoverRetiredVenue(address(venue));

        assertEq(redeemed, DEPOSIT, "the adapter's USDC came back");
        assertEq(booked, owed, "exactly the stored amount booked");
        assertEq(_escrow() - escrowBefore, owed, "to the currency's headroom");
        assertEq(meta.aU(), floatBefore, "the float is not credited");
        assertEq(_idle() - idleBefore, DEPOSIT, "the USDC is idle");
        assertEq(delistDoor.writtenOff(address(venue)), 0, "and the amount is spent");
        _assertBackingCoversTheCurrency("after the recovery");

        // A second call finds nothing left in the adapter, and books nothing.
        (redeemed, booked) = door.recoverRetiredVenue(address(venue));
        assertEq(booked, 0, "a second recovery books nothing");
        assertEq(_escrow() - escrowBefore, owed, "the escrow did not move again");
    }

    /// @dev USDC sent to the dead vault after the amount is spent comes back as idle USDC and books nothing
    function test_recover_aDonationAfterTheRecoveryBooksNothing() public {
        _retireAWrittenOffVenue();
        door.recoverRetiredVenue(address(venue));
        uint256 escrowBefore = _escrow();
        uint256 idleBefore = _idle();

        fundUSDC(address(venue), 777e6);
        (uint256 redeemed, uint256 booked) = door.recoverRetiredVenue(address(venue));

        assertEq(redeemed, 777e6);
        assertEq(booked, 0, "no stored amount is left to book against");
        assertEq(_escrow(), escrowBefore, "the escrow did not move");
        assertEq(_idle() - idleBefore, 777e6, "the donation is idle USDC");
    }

    /// @dev A donation made before the recovery cannot book more than the stored amount: the kept principal does not
    /// widen what the venue can pay back
    function test_recover_aDonationBeforeTheRecoveryCannotBookMoreThanTheStoredAmount() public {
        _retireAWrittenOffVenue();
        uint256 escrowBefore = _escrow();
        fundUSDC(address(venue), IERC20(Addresses.USDC).balanceOf(address(venue)) + 5_000e6);

        (uint256 redeemed, uint256 booked) = door.recoverRetiredVenue(address(venue));

        assertEq(redeemed, DEPOSIT + 5_000e6);
        assertEq(booked, owed, "the gift above the stored amount stays unbooked");
        assertEq(_escrow() - escrowBefore, owed);
        assertEq(delistDoor.writtenOff(address(venue)), 0);
    }

    /// @dev A part of the stored amount comes back first, and the rest books when it does
    function test_recover_aPartialPaymentBooksWhatCameBackAndKeepsTheRest() public {
        _retireAWrittenOffVenue();
        venue.lose(DEPOSIT / 4);
        uint256 escrowBefore = _escrow();

        (uint256 redeemed, uint256 booked) = door.recoverRetiredVenue(address(venue));

        assertEq(redeemed, DEPOSIT - DEPOSIT / 4);
        assertEq(booked, redeemed, "what came back books");
        assertEq(delistDoor.writtenOff(address(venue)), owed - booked, "and the rest stays owed");
        assertEq(_escrow() - escrowBefore, booked);

        fundUSDC(address(venue), DEPOSIT / 4);
        (, booked) = door.recoverRetiredVenue(address(venue));
        assertEq(booked, DEPOSIT / 4, "the rest books when it returns");
        assertEq(delistDoor.writtenOff(address(venue)), 0);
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

    /// @dev The recovery and the mark commute: a mark before the recovery and a mark after it leave the same books
    function test_recover_payThenMarkEqualsMarkThenPay() public {
        _retireAWrittenOffVenue();
        uint256 snapshot = vm.snapshotState();

        door.recoverRetiredVenue(address(venue));
        keeper.markYield();
        (uint256 floatA, uint256 escrowA, uint256 idleA, uint256 owedA) =
            (meta.aU(), _escrow(), _idle(), delistDoor.writtenOff(address(venue)));
        assertTrue(vm.revertToState(snapshot));

        keeper.markYield();
        door.recoverRetiredVenue(address(venue));

        assertEq(meta.aU(), floatA, "the float");
        assertEq(_escrow(), escrowA, "the escrow");
        assertEq(_idle(), idleA, "idle USDC");
        assertEq(delistDoor.writtenOff(address(venue)), owedA, "the stored amount");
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
        (, uint256 booked) = door.recoverRetiredVenue(address(venue));
        assertEq(booked, owed);
    }

    /// @dev Bounded over what comes back: the amount booked is at most what the adapter paid and at most what was owed,
    /// and the amount owed falls by exactly what booked
    /// forge-config: default.fuzz.runs = 256
    /// forge-config: pr.fuzz.runs = 256
    /// forge-config: ci.fuzz.runs = 256
    function test_fuzz_recover_neverBooksMoreThanWasPaidOrOwed(uint256 lostSeed, uint256 giftSeed) public {
        _retireAWrittenOffVenue();
        venue.lose(bound(lostSeed, 0, DEPOSIT));
        fundUSDC(address(venue), IERC20(Addresses.USDC).balanceOf(address(venue)) + bound(giftSeed, 0, 10_000e6));

        (uint256 redeemed, uint256 booked) = door.recoverRetiredVenue(address(venue));

        assertLe(booked, redeemed, "no more than was paid");
        assertLe(booked, owed, "no more than was owed");
        assertEq(delistDoor.writtenOff(address(venue)), owed - booked, "the amount fell by what booked");
        _assertBackingCoversTheCurrency("after the recovery");
    }
}
