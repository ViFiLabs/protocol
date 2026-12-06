// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {TEST_READ_GAS, TEST_WRITE_GAS} from "test/utils/AycCaps.sol";
import {Test} from "@forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";
import {IAYCRegistry} from "src/interfaces/core/IAYCRegistry.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {AycLibHarness} from "test/utils/AycLibHarness.sol";
import {AdapterAssetMock} from "test/utils/BaseAYCAdapterHarness.sol";
import {FaultyAYCAdapter} from "test/utils/FaultyAYCAdapter.sol";
import {AYC_KEEP_GAS_CAP} from "src/interfaces/core/IAYCRegistry.sol";

contract AycLibTest is Test {
    AdapterAssetMock internal asset;
    AycLibHarness internal core;
    FaultyAYCAdapter internal first;
    FaultyAYCAdapter internal second;
    uint256 internal constant CAP = 100e6;
    // The error is written as a signature, so that the suite compiles against the code before it.
    bytes4 internal constant FREEZE_WINDOW_BELOW_FLOOR =
        bytes4(keccak256("AYC__FreezeWindowBelowFloor(uint256,uint256)"));

    function setUp() public {
        asset = new AdapterAssetMock();
        // An open ramp: this suite is about the registry and its reads, not the cap ramp.
        core = new AycLibHarness(IERC20(address(asset)), DataTypes.RampParams(10_000, 10_000, 10_000, 0));
        first = new FaultyAYCAdapter(address(core), address(asset));
        second = new FaultyAYCAdapter(address(core), address(asset));
        asset.mint(address(core), 200e6);
    }

    function _list(FaultyAYCAdapter venue, uint256 cap) internal {
        core.listAdapter(
            address(venue), DataTypes.AdmissionParams(cap, 2_000, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS)
        );
    }

    function _fundBoth() internal {
        _list(first, CAP);
        _list(second, CAP);
        core.deployIdle(address(first), CAP);
        core.deployIdle(address(second), CAP);
    }

    /// @dev 60 of an 80 loss is assigned 30:50, so each venue's mark falls by its share: 22.5 and 37.5.
    /// Killed by: assigning in registration order (the first venue takes its whole 30 and a later
    /// recovery at the second never books).
    function test_lowerWatermarksForRaise_assignsOnlyRemainingReadableLosses() public {
        _fundBoth();
        first.lose(30e6);
        second.lose(50e6);

        core.lowerWatermarksForRaise(60e6);
        assertEq(core.aycMarked(address(first)), 77.5e6, "the first venue's share of the loss");
        assertEq(core.aycMarked(address(second)), 62.5e6, "and the second's");

        second.setUnreadable(true);
        core.lowerWatermarksForRaise(20e6);
        assertEq(core.aycMarked(address(first)), 70e6, "a fully assigned loss cannot be assigned again");
        assertEq(core.aycMarked(address(second)), 62.5e6, "an unreadable venue keeps its mark");
    }

    /// @dev What the raise takes off a venue's mark is what the venue owes back: its share of the 60 is 22.5 and 37.5,
    /// and the later 20 goes only to the venue that still answers.
    function test_lowerWatermarksForRaise_eachAssignedShareIsOwedByItsOwnVenue() public {
        _fundBoth();
        first.lose(30e6);
        second.lose(50e6);

        core.lowerWatermarksForRaise(60e6);
        assertEq(core.writtenDownOf(address(first)), 22.5e6, "the first venue owes its share");
        assertEq(core.writtenDownOf(address(second)), 37.5e6, "and the second its own");

        second.setUnreadable(true);
        core.lowerWatermarksForRaise(20e6);
        assertEq(core.writtenDownOf(address(first)), 30e6, "the rest goes to the venue that answers");
        assertEq(
            core.writtenDownOf(address(second)), 37.5e6, "an unreadable venue is assigned nothing and owes nothing more"
        );
    }

    function test_lowerWatermarksForRaise_aHealthyVenueOwesNothing() public {
        _fundBoth();
        first.lose(30e6);
        core.lowerWatermarksForRaise(40e6);
        assertEq(core.writtenDownOf(address(first)), 30e6, "only the loss it has is assigned");
        assertEq(core.writtenDownOf(address(second)), 0, "a venue with no loss owes nothing");
    }

    /// @dev Over the losses and the amount raised, a venue owes exactly what its mark fell by, and the venues together owe
    /// the amount assigned: the smaller of the raise and the losses
    function test_fuzz_lowerWatermarksForRaise_theOwedAmountIsTheFallOfTheMark(
        uint256 firstSeed,
        uint256 secondSeed,
        uint256 raiseSeed
    ) public {
        _fundBoth();
        uint256 firstLoss = bound(firstSeed, 0, CAP - 1);
        uint256 secondLoss = bound(secondSeed, 0, CAP - 1);
        uint256 realized = bound(raiseSeed, 0, 2 * CAP);
        first.lose(firstLoss);
        second.lose(secondLoss);

        core.lowerWatermarksForRaise(realized);

        uint256 owedFirst = core.writtenDownOf(address(first));
        uint256 owedSecond = core.writtenDownOf(address(second));
        assertEq(owedFirst, CAP - core.aycMarked(address(first)), "the first venue owes the fall of its mark");
        assertEq(owedSecond, CAP - core.aycMarked(address(second)), "and the second its own");
        assertEq(owedFirst + owedSecond, realized < firstLoss + secondLoss ? realized : firstLoss + secondLoss);
        assertLe(owedFirst, firstLoss, "no venue owes more than it lost");
        assertLe(owedSecond, secondLoss);
    }

    function test_lowerWatermarksForRaise_leavesHealthyVenueUnchanged() public {
        _fundBoth();
        first.lose(30e6);
        core.lowerWatermarksForRaise(40e6);
        assertEq(core.aycMarked(address(first)), 70e6);
        assertEq(core.aycMarked(address(second)), CAP, "other losses do not lower a healthy venue");
    }

    function test_listAdapter_storesAndEmitsFixedAdmissionRows() public {
        DataTypes.AdmissionParams memory params =
            DataTypes.AdmissionParams(CAP, 500, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS);
        vm.expectEmit(true, false, false, true, address(core));
        emit IAYCRegistry.AdapterListed(address(first), params);
        core.listAdapter(address(first), params);
        _list(second, 0);
        assertEq(core.adapterCount(), 2);
        assertEq(core.adapters(0), address(first));
        assertEq(core.adapters(1), address(second));
        DataTypes.AdmissionParams memory stored = core.admissionParams(address(first));
        assertEq(stored.exposureCap, CAP);
        assertEq(stored.maxGainBps, 500);
        assertEq(stored.maxAge, 21 days);
    }

    function test_listAdapter_refusesZeroDuplicateAndCodelessAddresses() public {
        vm.expectRevert(Errors.AYC__ZeroAdapter.selector);
        core.listAdapter(address(0), DataTypes.AdmissionParams(CAP, 0, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS));
        address noCode = makeAddr("no code");
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__AdapterHasNoCode.selector, noCode));
        core.listAdapter(noCode, DataTypes.AdmissionParams(CAP, 0, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS));
        _list(first, CAP);
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__AlreadyListed.selector, address(first)));
        _list(first, CAP);
        assertEq(core.adapterCount(), 1);
    }

    function test_listAdapter_refusesWrongCoreWrongAssetAndAsynchronousVenue() public {
        FaultyAYCAdapter wrong = new FaultyAYCAdapter(address(this), address(asset));
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__WrongCore.selector, address(core), address(this)));
        _list(wrong, CAP);
        wrong = new FaultyAYCAdapter(address(core), address(0x1234));
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__WrongUsdc.selector, address(asset), address(0x1234)));
        _list(wrong, CAP);
        first.setSynchronous(false);
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__AsynchronousAdapter.selector, address(first)));
        _list(first, CAP);
        assertEq(core.adapterCount(), 0);
    }

    function test_listAdapter_refusesGainCeilingAboveRange() public {
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__GainCeilingOutOfRange.selector, 10_001));
        core.listAdapter(
            address(first), DataTypes.AdmissionParams(CAP, 10_001, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS)
        );
    }

    function test_listAdapter_acceptsMaxAgeBounds() public {
        core.listAdapter(
            address(first), DataTypes.AdmissionParams(CAP, 500, 1 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS)
        );
        core.listAdapter(
            address(second), DataTypes.AdmissionParams(CAP, 500, 30 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS)
        );
        assertEq(core.admissionParams(address(first)).maxAge, 1 days);
        assertEq(core.admissionParams(address(second)).maxAge, 30 days);
    }

    /// @dev The freeze window runs from the Curator's longest delay plus the write-down lead (4 days) to the pause
    /// maximum, both ends inclusive
    function test_listAdapter_refusesAFreezeWindowOutsideItsRange() public {
        vm.expectRevert(abi.encodeWithSelector(FREEZE_WINDOW_BELOW_FLOOR, 0, 4 days));
        core.listAdapter(address(first), DataTypes.AdmissionParams(CAP, 500, 21 days, 0, TEST_READ_GAS, TEST_WRITE_GAS));
        vm.expectRevert(abi.encodeWithSelector(FREEZE_WINDOW_BELOW_FLOOR, 4 days - 1, 4 days));
        core.listAdapter(
            address(first), DataTypes.AdmissionParams(CAP, 500, 21 days, 4 days - 1, TEST_READ_GAS, TEST_WRITE_GAS)
        );
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__FreezeWindowOutOfRange.selector, 7 days + 1, 7 days));
        core.listAdapter(
            address(first), DataTypes.AdmissionParams(CAP, 500, 21 days, 7 days + 1, TEST_READ_GAS, TEST_WRITE_GAS)
        );
        core.listAdapter(
            address(first), DataTypes.AdmissionParams(CAP, 500, 21 days, 4 days, TEST_READ_GAS, TEST_WRITE_GAS)
        );
        core.listAdapter(
            address(second), DataTypes.AdmissionParams(CAP, 500, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS)
        );
        assertEq(core.admissionParams(address(first)).freezeWindow, 4 days);
        assertEq(core.admissionParams(address(second)).freezeWindow, 7 days);
    }

    function test_listAdapter_refusesMaxAgeOutsideRange() public {
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__MaxAgeOutOfRange.selector, 0));
        core.listAdapter(address(first), DataTypes.AdmissionParams(CAP, 500, 0, 7 days, TEST_READ_GAS, TEST_WRITE_GAS));
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__MaxAgeOutOfRange.selector, 1 days - 1));
        core.listAdapter(
            address(first), DataTypes.AdmissionParams(CAP, 500, 1 days - 1, 7 days, TEST_READ_GAS, TEST_WRITE_GAS)
        );
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__MaxAgeOutOfRange.selector, 30 days + 1));
        core.listAdapter(
            address(first), DataTypes.AdmissionParams(CAP, 500, 30 days + 1, 7 days, TEST_READ_GAS, TEST_WRITE_GAS)
        );
    }

    function test_read_treatsTheAgeBoundaryAsFreshAndFutureTimestampAsStale() public {
        vm.warp(100 days);
        _list(first, CAP);
        core.deployIdle(address(first), CAP);
        asset.mint(address(first), 10e6);

        first.setPriceUpdatedAt(block.timestamp - 21 days);
        assertEq(core.aycValue(), 110e6, "age equal to maxAge is fresh");

        first.setPriceUpdatedAt(block.timestamp - 21 days - 1);
        assertEq(core.aycValue(), CAP, "maxAge plus one is stale");

        first.setPriceUpdatedAt(block.timestamp + 1);
        assertEq(core.aycValue(), CAP, "a future timestamp is stale");
    }

    function test_frozenHeld_countsAStaleVenueWatermark() public {
        vm.warp(100 days);
        _list(first, CAP);
        core.deployIdle(address(first), CAP);
        first.setPriceUpdatedAt(block.timestamp - 21 days - 1);

        assertEq(core.frozenHeld(), CAP);
    }

    function test_frozenHeld_ignoresAnEmptyStaleVenue() public {
        vm.warp(100 days);
        _list(first, CAP);
        first.setPriceUpdatedAt(block.timestamp - 21 days - 1);

        assertEq(core.frozenHeld(), 0);
    }

    function test_frozenHeld_ignoresAFreshVenue() public {
        _list(first, CAP);
        core.deployIdle(address(first), CAP);

        assertEq(core.frozenHeld(), 0);
    }

    function test_frozenHeld_countsAnUnreadableVenueWatermark() public {
        _list(first, CAP);
        core.deployIdle(address(first), CAP);
        first.setUnreadable(true);

        assertEq(core.frozenHeld(), CAP);
    }

    function test_deployIdle_capUsesPrincipalAndRefusesCapPlusOne() public {
        _list(first, CAP);
        core.deployIdle(address(first), CAP);
        asset.mint(address(first), 10e6);
        assertEq(core.aycValue(), 110e6);
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__ExposureCapExceeded.selector, address(first), CAP, 1, CAP));
        core.deployIdle(address(first), 1);
        assertEq(first.principal(), CAP);
        assertEq(core.aycMarked(address(first)), CAP);
    }

    function test_deployIdle_zeroCapRetainsVenueAndDisablesEvenZeroDeposit() public {
        _list(first, 0);
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__ExposureCapExceeded.selector, address(first), 0, 0, 0));
        core.deployIdle(address(first), 0);
        assertEq(core.adapters(0), address(first));
        assertEq(core.aycValue(), 0);
    }

    function test_deployIdle_refusesAnUnlistedVenue() public {
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__NotListed.selector, address(first)));
        core.deployIdle(address(first), 1);
    }

    /*  delisting  */

    function test_delistAdapter_removesTheRowEmitsAndKeepsPaymentOrder() public {
        _list(first, CAP);
        _list(second, CAP);
        vm.expectEmit(true, false, false, false, address(core));
        emit IAYCRegistry.AdapterDelisted(address(first));
        core.delistAdapter(address(first));
        assertEq(core.adapterCount(), 1);
        assertEq(core.adapters(0), address(second), "the later venue moves up");
        DataTypes.AdmissionParams memory stored = core.admissionParams(address(first));
        assertEq(stored.exposureCap, 0, "the admission row is cleared");
        assertEq(stored.maxGainBps, 0);
        assertEq(stored.maxAge, 0);
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__NotListed.selector, address(first)));
        core.deployIdle(address(first), 1);
    }

    function test_delistAdapter_removesTheOnlyAndTheLastVenue() public {
        _list(first, CAP);
        core.delistAdapter(address(first));
        assertEq(core.adapterCount(), 0);
        _list(first, CAP);
        _list(second, CAP);
        core.delistAdapter(address(second));
        assertEq(core.adapterCount(), 1);
        assertEq(core.adapters(0), address(first));
    }

    function test_delistAdapter_refusesAnUnlistedVenue() public {
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__NotListed.selector, address(first)));
        core.delistAdapter(address(first));
    }

    function test_delistAdapter_refusesNonzeroPrincipalAlone() public {
        _list(first, CAP);
        core.deployIdle(address(first), CAP);
        core.setMarked(address(first), 0);
        first.lose(CAP);
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__VenueNotEmpty.selector, address(first), CAP, 0, 0));
        core.delistAdapter(address(first));
    }

    function test_delistAdapter_refusesNonzeroWatermarkAlone() public {
        _list(first, CAP);
        core.setMarked(address(first), 1);
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__VenueNotEmpty.selector, address(first), 0, 1, 0));
        core.delistAdapter(address(first));
    }

    /// @dev A funded venue fails all three checks at once. The valuation check alone cannot be
    /// isolated on `BaseAYCAdapter`, which reports zero value while its principal is zero, so a
    /// donation to an unfunded venue does not block delisting.
    function test_delistAdapter_refusesAFundedVenue() public {
        _fundBoth();
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__VenueNotEmpty.selector, address(first), CAP, CAP, CAP));
        core.delistAdapter(address(first));
        assertEq(core.adapterCount(), 2);
    }

    /// @dev A failed read cannot prove the venue is empty, so it is never delisted. The unreadable
    /// venue has to be unwound or fixed first, then delisted once its read works again.
    function test_delistAdapter_refusesAnUnreadableVenueEvenWhenItLooksEmpty() public {
        _list(first, CAP);
        first.setUnreadable(true);
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__UnreadableVenue.selector, address(first)));
        core.delistAdapter(address(first));
        first.setUnreadable(false);
        core.delistAdapter(address(first));
        assertEq(core.adapterCount(), 0);
    }

    function test_delistAdapter_removesAnEmptyStaleVenue() public {
        vm.warp(100 days);
        _list(first, CAP);
        first.setPriceUpdatedAt(block.timestamp - 21 days - 1);
        core.delistAdapter(address(first));
        assertEq(core.adapterCount(), 0);
    }

    function test_delistAdapter_succeedsOnceFundUnwoundTheVenueAndLeavesTheOtherUntouched() public {
        _fundBoth();
        core.fund(CAP);
        assertEq(first.principal(), 0);
        assertEq(core.aycMarked(address(first)), 0);
        core.delistAdapter(address(first));
        assertEq(core.adapterCount(), 1);
        assertEq(core.adapters(0), address(second));
        assertEq(core.aycValue(), CAP, "the other venue's value is unchanged");
        assertEq(core.aycMarked(address(second)), CAP);
        assertEq(second.principal(), CAP);
        core.fund(2 * CAP);
        assertEq(asset.balanceOf(address(core)), 2 * CAP, "the other venue still pays");
    }

    /// @dev Every registry read skips a delisted venue: a balance or a failed read there changes
    /// nothing, and `fund` never calls it.
    function test_delistAdapter_removedVenueIsNotIteratedByAnyRegistryRead() public {
        _fundBoth();
        core.fund(CAP);
        core.delistAdapter(address(first));
        asset.mint(address(first), 7e6);
        assertEq(core.aycValue(), CAP);
        first.setUnreadable(true);
        (uint256 total, address[] memory failed) = core.aycStatus();
        assertEq(total, CAP);
        assertEq(failed.length, 0);
        (uint256 snapTotal, uint256[] memory values,) = core.snapshot();
        assertEq(snapTotal, CAP);
        assertEq(values.length, 1);
        first.setCannotPay(true);
        core.fund(CAP + CAP / 2);
        assertEq(asset.balanceOf(address(first)), 7e6, "fund did not touch the delisted venue");
        assertEq(second.principal(), CAP / 2, "the listed venue paid");
    }

    /// @dev A venue that returns has no watermark and no principal from its first life: it is
    /// treated as new, so a deposit books only its own amount.
    function test_delistAdapter_relistedVenueCarriesNoStaleWatermark() public {
        _list(first, CAP);
        core.deployIdle(address(first), CAP);
        core.fund(2 * CAP);
        core.delistAdapter(address(first));
        core.listAdapter(
            address(first), DataTypes.AdmissionParams(40e6, 500, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS)
        );
        assertEq(core.aycMarked(address(first)), 0);
        assertEq(core.admissionParams(address(first)).exposureCap, 40e6, "new row, not the old one");
        assertEq(core.adapters(0), address(first));
        core.deployIdle(address(first), 40e6);
        assertEq(core.aycMarked(address(first)), 40e6);
        assertEq(core.aycValue(), 40e6);
    }

    /*  delisting sweeps what the venue still holds  */

    /// @dev A full pull of a venue at its gain ceiling clears the basis on the capped value, so the
    /// value above the ceiling stays in the venue, where no read counts it. The delisting returns it
    /// to the core as idle USDC with the basis and the watermark still at zero.
    function test_delistAdapter_sweepsTheValueAboveTheCeilingToTheCore() public {
        _list(first, CAP);
        core.deployIdle(address(first), CAP);
        asset.mint(address(first), 50e6);
        assertEq(core.aycValue(), 120e6, "the venue reads at its ceiling, 100e6 plus 20%");

        core.fund(220e6);
        assertEq(first.principal(), 0, "the pull of the whole counted value clears the basis");
        assertEq(core.aycMarked(address(first)), 0);
        assertEq(asset.balanceOf(address(first)), 30e6, "and the value above the ceiling stays in the venue");
        assertEq(asset.balanceOf(address(core)), 220e6);

        core.delistAdapter(address(first));

        assertEq(asset.balanceOf(address(first)), 0, "the venue holds nothing");
        assertEq(asset.balanceOf(address(core)), 250e6, "the core's idle rose by the excess");
        assertEq(first.principal(), 0, "the basis is unchanged");
        assertEq(core.aycMarked(address(first)), 0, "and so is the watermark");
        assertEq(core.adapterCount(), 0);
    }

    function test_delistAdapter_sweepsATransferMadeAfterTheVenueWasEmptied() public {
        _list(first, CAP);
        core.deployIdle(address(first), CAP);
        core.fund(200e6);
        assertEq(asset.balanceOf(address(first)), 0);
        asset.mint(address(first), 7e6);

        core.delistAdapter(address(first));

        assertEq(asset.balanceOf(address(first)), 0);
        assertEq(asset.balanceOf(address(core)), 207e6);
    }

    /// @dev A venue that cannot redeem does not keep the delisting from going through: the venue leaves the
    /// registry and the other venue keeps its place, the value stays in the adapter, and listing the adapter
    /// again and delisting it once the venue can pay moves the value to the core.
    function test_delistAdapter_completesAndLeavesTheValueWhenTheSweepReverts() public {
        _list(first, CAP);
        _list(second, CAP);
        core.deployIdle(address(first), CAP);
        asset.mint(address(first), 50e6);
        core.fund(220e6);
        first.setSweepFails(true);

        core.delistAdapter(address(first));

        assertEq(core.adapterCount(), 1, "the venue is delisted");
        assertEq(core.adapters(0), address(second), "the other venue keeps its place");
        assertEq(core.admissionParams(address(first)).exposureCap, 0, "the row is gone");
        assertEq(asset.balanceOf(address(first)), 30e6, "the value stays in the adapter");

        first.setSweepFails(false);
        core.listAdapter(
            address(first), DataTypes.AdmissionParams(0, 2_000, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS)
        );
        core.delistAdapter(address(first));
        assertEq(core.adapterCount(), 1);
        assertEq(asset.balanceOf(address(first)), 0, "the second delisting sweeps it");
        assertEq(asset.balanceOf(address(core)), 250e6, "to the core");
    }

    /// @dev The core takes what a short venue pays: the delisting does not revert and no ledger is told
    /// of the shortfall, because the basis and the watermark are zero.
    function test_delistAdapter_takesWhatAShortVenuePays() public {
        _list(first, CAP);
        core.deployIdle(address(first), CAP);
        asset.mint(address(first), 50e6);
        core.fund(220e6);
        first.setSweepShortBy(2);

        core.delistAdapter(address(first));

        assertEq(asset.balanceOf(address(core)), 220e6 + 30e6 - 2, "the core received what the venue paid");
        assertEq(core.aycMarked(address(first)), 0);
        assertEq(core.adapterCount(), 0);
    }

    /// @dev Nothing reaches a delisted venue from the core, but listing it again and delisting it again sweeps
    /// what arrived in between.
    function test_delistAdapter_aTransferAfterTheDelistingIsSweptByTheNextDelisting() public {
        _list(first, CAP);
        core.deployIdle(address(first), CAP);
        core.fund(200e6);
        core.delistAdapter(address(first));
        asset.mint(address(first), 9e6);
        assertEq(asset.balanceOf(address(core)), 200e6, "the transfer is not swept by itself");

        _list(first, CAP);
        core.delistAdapter(address(first));

        assertEq(asset.balanceOf(address(first)), 0);
        assertEq(asset.balanceOf(address(core)), 209e6);
    }

    /// @dev The swept USDC is idle in the core and no venue's value, so a relisted venue starts with no
    /// allowance from it.
    function test_delistAdapter_sweptValueRenewsNoAllowanceOnRelisting() public {
        _list(first, CAP);
        core.deployIdle(address(first), CAP);
        asset.mint(address(first), 50e6);
        core.fund(220e6);
        core.delistAdapter(address(first));

        _list(first, CAP);

        assertEq(core.aycValue(), 0, "the relisted venue counts nothing");
        assertEq(core.aycMarked(address(first)), 0);
        assertEq(first.principal(), 0);
        assertEq(first.valuationInUSDC(), 0);
    }

    /// @dev A venue that answers with an old or a future price time is stale, and the error
    /// carries the time it reported. A venue whose time read fails is unreadable.
    function test_deployIdle_namesTheCauseOfASilentVenue() public {
        vm.warp(100 days);
        _list(first, CAP);
        uint256 old = block.timestamp - 21 days - 1;
        first.setPriceUpdatedAt(old);
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__StaleVenue.selector, address(first), old, 21 days));
        core.deployIdle(address(first), CAP);

        first.setPriceUpdatedAt(block.timestamp + 1);
        vm.expectRevert(
            abi.encodeWithSelector(Errors.AYC__StaleVenue.selector, address(first), block.timestamp + 1, 21 days)
        );
        core.deployIdle(address(first), CAP);

        first.setPriceUpdatedAtUnreadable(true);
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__UnreadableVenue.selector, address(first)));
        core.deployIdle(address(first), CAP);
    }

    /// @dev A floored principal can reach zero on a pull below the whole value. The remaining
    /// watermark records the loss until a mark settles it.
    function test_fund_keepsTheWatermarkWhenTheFlooredPrincipalReachesZero() public {
        _list(first, CAP);
        core.deployIdle(address(first), 10);
        asset.mint(address(first), 1);
        core.setMarked(address(first), 12);
        assertEq(first.valuationInUSDC(), 11);

        core.fund(asset.balanceOf(address(core)) + 10);

        assertEq(first.principal(), 0);
        assertEq(core.aycMarked(address(first)), 1);
    }

    /// @dev The venue's unreadable zero position is counted at zero, while its remaining
    /// watermark stays until a mark books the loss. Delisting waits for that settlement.
    function test_fund_keepsTheWatermarkOfAVenueItEmpties() public {
        _list(first, CAP);
        core.deployIdle(address(first), CAP);
        first.lose(3e6);
        uint256 live = first.valuationInUSDC();
        assertEq(live, CAP - 3e6);

        core.fund(asset.balanceOf(address(core)) + live);

        assertEq(first.principal(), 0);
        assertEq(core.aycMarked(address(first)), 3e6);
        first.setUnreadable(true);
        assertEq(core.aycValue(), 0);
        assertEq(core.frozenHeld(), 0);
        first.setUnreadable(false);
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__VenueNotEmpty.selector, address(first), 0, 3e6, 0));
        core.delistAdapter(address(first));
    }

    function test_fund_keepsTheUnbookedLossWhenItEmptiesAVenue() public {
        _list(first, CAP);
        core.deployIdle(address(first), CAP);
        first.lose(3e6);
        uint256 live = first.valuationInUSDC();

        core.fund(asset.balanceOf(address(core)) + live);

        assertEq(first.principal(), 0);
        assertEq(core.aycMarked(address(first)), 3e6, "the next mark still has the loss to book");
    }

    function test_fund_carriesGainAboveTheWatermarkAcrossPartAndFullPulls() public {
        _list(first, CAP);
        core.deployIdle(address(first), CAP);
        asset.mint(address(first), 10e6);

        core.fund(asset.balanceOf(address(core)) + 105e6);
        assertEq(core.aycMarked(address(first)), 0);
        assertEq(core.pendingGain(), 5e6);

        core.fund(asset.balanceOf(address(core)) + 5e6);
        assertEq(first.principal(), 0);
        assertEq(core.pendingGain(), 10e6, "the emptied venue's gain is carried once");
    }

    function test_fund_doesNotCarryClosedVenueGain() public {
        _list(first, CAP);
        core.deployIdle(address(first), CAP);
        asset.mint(address(first), 10e6);
        core.stepAdapterCap(address(first), 0, AYC_KEEP_GAS_CAP, AYC_KEEP_GAS_CAP);

        core.fund(asset.balanceOf(address(core)) + 105e6);
        assertEq(core.pendingGain(), 0);
    }

    function test_fund_carriesOnlyGainInsideTheVenueCeiling() public {
        _list(first, CAP);
        core.deployIdle(address(first), CAP);
        asset.mint(address(first), 50e6);
        assertEq(first.valuationInUSDC(), 120e6);

        core.fund(asset.balanceOf(address(core)) + 110e6);
        assertEq(core.pendingGain(), 10e6);
        uint256 remaining = first.valuationInUSDC();
        core.fund(asset.balanceOf(address(core)) + remaining);
        assertApproxEqAbs(core.pendingGain(), 20e6, 1, "the value above the ceiling stays unbooked");
    }

    function test_fund_pullsInListingOrderAndStopsAtTheRequiredAmount() public {
        _fundBoth();
        core.fund(150e6);
        assertEq(asset.balanceOf(address(core)), 150e6);
        assertEq(first.principal(), 0);
        assertEq(second.principal(), 50e6);
        assertEq(core.aycMarked(address(first)), 0);
        assertEq(core.aycMarked(address(second)), 50e6);
    }

    /// @dev A venue's value is not what it can pay right now: a lending vault's withdrawal
    /// can revert above its own liquidity bound even though the position is worth more. Before
    /// the fix, a pull sized only by value (100) would hit that bound, revert whole, and skip
    /// the venue entirely -- `fund(120)` would then revert `VenueCannotPay` even though 160 is
    /// really available between the two venues. The fix caps the pull by `withdrawableNow()`
    /// first, so the venue pays what it can and the rest is pulled from the next one.
    function test_fund_pullsPartialLiquidityBeforeMovingToTheNextVenue() public {
        _list(first, CAP);
        _list(second, CAP);
        core.deployIdle(address(first), CAP);
        core.deployIdle(address(second), CAP);
        first.setLiquidityCap(60e6);

        core.fund(120e6);

        assertEq(asset.balanceOf(address(core)), 120e6, "both venues' liquid portions were pulled");
        assertEq(first.principal(), 40e6, "first paid exactly its 60 of liquidity");
        assertEq(second.principal(), 40e6, "second paid the remaining 60");
        assertEq(core.aycMarked(address(first)), 40e6);
        assertEq(core.aycMarked(address(second)), 40e6);
    }

    /// @dev A failed `withdrawableNow` read must not block the pull: it is treated the same as
    /// a reported zero, "unknown", and the existing `withdrawExact` try/catch is still what
    /// decides whether the venue can actually pay. `first` answers `valuationInUSDC` normally
    /// here -- only its liquidity read fails -- so without the "unknown, don't cap" rule the
    /// pull would be capped at zero and the venue skipped even though it can pay in full.
    function test_fund_treatsAFailedLiquidityReadAsUnknownNotIlliquid() public {
        _fundBoth();
        first.setLiquidityUnreadable(true);
        core.fund(120e6);
        assertEq(asset.balanceOf(address(core)), 120e6, "first paid in full despite the failed liquidity read");
        assertEq(first.principal(), 0);
        assertEq(second.principal(), 80e6);
    }

    function test_fund_skipsUnreadableVenueAndReportsItsHeldValue() public {
        _fundBoth();
        first.setUnreadable(true);
        vm.expectEmit(true, false, false, true, address(core));
        emit IAYCRegistry.AdapterUnreadable(address(first), CAP);
        core.fund(80e6);
        assertEq(first.principal(), CAP);
        assertEq(second.principal(), 20e6);
        (uint256 value, address[] memory failed) = core.aycStatus();
        assertEq(value, 120e6);
        assertEq(failed.length, 1);
        assertEq(failed[0], address(first));
        (uint256 total, uint256[] memory values, bool[] memory readable) = core.snapshot();
        assertEq(total, value);
        assertEq(values[0], CAP);
        assertFalse(readable[0]);
        assertTrue(readable[1]);
    }

    function test_staleVenueUsesItsWatermarkEverywhereButFundStillPulls() public {
        vm.warp(100 days);
        _list(first, CAP);
        core.deployIdle(address(first), CAP);
        asset.mint(address(first), 10e6);
        first.setPriceUpdatedAt(block.timestamp - 21 days - 1);

        assertEq(core.aycValue(), CAP);
        (uint256 statusTotal, address[] memory silent) = core.aycStatus();
        assertEq(statusTotal, CAP);
        assertEq(silent.length, 1);
        assertEq(silent[0], address(first));
        (uint256 snapshotTotal, uint256[] memory values, bool[] memory readable) = core.snapshot();
        assertEq(snapshotTotal, CAP);
        assertEq(values[0], CAP);
        assertFalse(readable[0]);

        core.fund(150e6);
        assertEq(asset.balanceOf(address(core)), 150e6, "fund still pulled from the stale venue");
        assertEq(asset.balanceOf(address(first)), 60e6);
    }

    function test_priceUpdatedAtRevertMakesTheVenueSilent() public {
        _list(first, CAP);
        core.deployIdle(address(first), CAP);
        asset.mint(address(first), 10e6);
        first.setPriceUpdatedAtUnreadable(true);

        assertEq(core.aycValue(), CAP);
        (, address[] memory silent) = core.aycStatus();
        assertEq(silent.length, 1);
        assertEq(silent[0], address(first));
    }

    function test_fund_skipsVenueThatCannotPay() public {
        _fundBoth();
        first.setCannotPay(true);
        core.fund(80e6);
        assertEq(first.principal(), CAP);
        assertEq(second.principal(), 20e6);
    }

    function test_fund_rollsBackShortPaymentBeforeTryingNextVenue() public {
        _fundBoth();
        first.setShortPay(true);
        core.fund(80e6);
        assertEq(asset.balanceOf(address(first)), CAP);
        assertEq(first.principal(), CAP);
        assertEq(asset.balanceOf(address(core)), 80e6);
        assertEq(second.principal(), 20e6);
    }

    function test_fund_rollsBackPostPullReadFailureBeforeTryingNextVenue() public {
        _fundBoth();
        first.setFailAfterPull(true);
        core.fund(80e6);
        assertFalse(first.unreadable());
        assertEq(first.principal(), CAP);
        assertEq(asset.balanceOf(address(first)), CAP);
        assertEq(second.principal(), 20e6);
    }

    function test_fund_exhaustionRollsBackSuccessfulEarlierPulls() public {
        _fundBoth();
        second.setCannotPay(true);
        vm.expectRevert(
            abi.encodeWithSelector(
                MetaVifi.VenueCannotPay.selector,
                CAP,
                150e6,
                hex"08c379a0" // the Error(string) selector, the first four bytes of the venue's revert
            )
        );
        core.fund(150e6);
        assertEq(asset.balanceOf(address(core)), 0);
        assertEq(first.principal(), CAP);
        assertEq(core.aycMarked(address(first)), CAP);
    }

    function test_fund_idleCashAvoidsVenueReads() public {
        _list(first, CAP);
        first.setUnreadable(true);
        core.fund(100e6);
        assertEq(asset.balanceOf(address(core)), 200e6);
    }

    function test_deployIdle_repeatedDepositsAndWithdrawalUseRemainingBasis() public {
        _list(first, CAP);
        core.deployIdle(address(first), 60e6);
        core.deployIdle(address(first), 40e6);
        asset.burn(address(core), 100e6);
        core.fund(25e6);
        assertEq(first.principal(), 75e6);
        core.deployIdle(address(first), 25e6);
        assertEq(first.principal(), CAP);
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__ExposureCapExceeded.selector, address(first), CAP, 1, CAP));
        core.deployIdle(address(first), 1);
    }

    function test_fuzz_deployIdle_capBoundary(uint96 capSeed, uint96 initialSeed) public {
        uint256 cap = bound(uint256(capSeed), 1, 200e6);
        uint256 initial = bound(uint256(initialSeed), 0, cap);
        _list(first, cap);
        core.deployIdle(address(first), initial);
        core.deployIdle(address(first), cap - initial);
        assertEq(first.principal(), cap);
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__ExposureCapExceeded.selector, address(first), cap, 1, cap));
        core.deployIdle(address(first), 1);
    }

    function test_deployIdle_refusesLossDuringDeposit() public {
        _list(first, 200e6);
        core.deployIdle(address(first), 100e6);
        first.setDepositLoss(120e6);
        vm.expectRevert(abi.encodeWithSelector(Errors.AYCAdapter__DepositFrictionExceeded.selector, 100e6, 120e6));
        core.deployIdle(address(first), 100e6);
        assertEq(core.aycMarked(address(first)), 100e6);
        assertEq(core.aycValue(), 100e6);
        assertEq(first.principal(), 100e6);
        assertEq(asset.balanceOf(address(core)), 100e6, "the refused deployment left the float alone");
    }

    /// @dev A deposit that lowers the venue's value: the fall is booked off the watermark and charged as friction.
    function test_deployIdle_booksAValueFallDuringDepositWithinTheBound() public {
        _list(first, 200e6);
        core.deployIdle(address(first), 100e6);
        first.setDepositLoss(2);
        assertEq(core.deployIdle(address(first), 1), 2, "one unit sent plus one unit of fall");
        assertEq(core.aycMarked(address(first)), 100e6 - 1);
        assertEq(first.principal(), 100e6 + 1);
    }

    function test_deployIdle_booksLossDuringDepositWithinTheBound() public {
        _list(first, 200e6);
        core.deployIdle(address(first), 100e6);
        first.setDepositLoss(2);
        assertEq(core.deployIdle(address(first), 100e6), 2);
        assertEq(core.aycMarked(address(first)), 200e6 - 2);
        assertEq(core.aycValue(), 200e6 - 2);
        assertEq(first.principal(), 200e6);
    }

    function test_fund_reportsWithdrawalFrictionAgainstOnlyThePayingVenue() public {
        _fundBoth();
        first.setWithdrawalLoss(2);
        assertEq(core.fund(80e6), 2);
        assertEq(asset.balanceOf(address(core)), 80e6);
        assertEq(core.aycMarked(address(first)), 20e6 - 2);
        assertEq(core.aycMarked(address(second)), CAP);
    }
}
