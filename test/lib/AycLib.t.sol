// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {TEST_GAIN_RATE_BPS, TEST_READ_GAS, TEST_WRITE_GAS} from "test/utils/AycCaps.sol";

import {Test} from "@forge-std/Test.sol";

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";

import {DataTypes} from "src/utils/DataTypes.sol";

import {Errors} from "src/utils/Errors.sol";

import {IAYCRegistry} from "src/interfaces/core/IAYCRegistry.sol";

import {AycLibHarness} from "test/utils/AycLibHarness.sol";

import {AycLibReserveHarness} from "test/utils/AycLibReserveHarness.sol";

import {AdapterAssetMock} from "test/utils/BaseAYCAdapterHarness.sol";

import {FaultyAYCAdapter} from "test/utils/FaultyAYCAdapter.sol";

import {AYC_KEEP_GAS_CAP} from "src/interfaces/core/IAYCRegistry.sol";

contract AycLibTest is Test {
    AdapterAssetMock internal asset;
    AycLibHarness internal metaVifi;
    FaultyAYCAdapter internal first;
    FaultyAYCAdapter internal second;
    uint256 internal constant CAP = 100e6;
    // The error is written as a signature, so that the suite compiles against the code before it.
    bytes4 internal constant FREEZE_WINDOW_BELOW_FLOOR =
        bytes4(keccak256("AYC__FreezeWindowBelowFloor(uint256,uint256)"));

    function setUp() public {
        asset = new AdapterAssetMock();
        // An open ramp: this suite is about the registry and its reads, not the cap ramp.
        metaVifi = new AycLibHarness(IERC20(address(asset)), DataTypes.RampParams(10_000, 10_000, 10_000, 0));
        first = new FaultyAYCAdapter(address(metaVifi), address(asset));
        second = new FaultyAYCAdapter(address(metaVifi), address(asset));
        asset.mint(address(metaVifi), 200e6);
    }

    function _list(FaultyAYCAdapter venue, uint256 cap) internal {
        metaVifi.listAdapter(
            address(venue),
            DataTypes.AdmissionParams(cap, 2_000, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS)
        );
    }

    /// @dev Light caps, so that the four venues the registry holds fit the one-transaction gas bound
    function _listLight(FaultyAYCAdapter venue) internal {
        metaVifi.listAdapter(
            address(venue), DataTypes.AdmissionParams(CAP, 2_000, TEST_GAIN_RATE_BPS, 21 days, 7 days, 100_000, 150_000)
        );
    }

    function _fundBoth() internal {
        _list(first, CAP);
        _list(second, CAP);
        metaVifi.deployIdle(address(first), CAP);
        metaVifi.deployIdle(address(second), CAP);
    }

    /// @dev 60 of an 80 loss is assigned 30:50, so each venue's mark falls by its share: 22.5 and 37.5.
    /// Killed by: assigning in registration order (the first venue takes its whole 30 and a later
    /// recovery at the second never books).
    function test_lowerWatermarksForRaise_assignsOnlyRemainingReadableLosses() public {
        _fundBoth();
        first.lose(30e6);
        second.lose(50e6);

        metaVifi.lowerWatermarksForRaise(60e6);
        assertEq(metaVifi.aycMarked(address(first)), 77.5e6, "the first venue's share of the loss");
        assertEq(metaVifi.aycMarked(address(second)), 62.5e6, "and the second's");

        second.setUnreadable(true);
        metaVifi.lowerWatermarksForRaise(20e6);
        assertEq(metaVifi.aycMarked(address(first)), 70e6, "a fully assigned loss cannot be assigned again");
        assertEq(metaVifi.aycMarked(address(second)), 62.5e6, "an unreadable venue keeps its mark");
    }

    function test_lowerWatermarksForRaise_leavesHealthyVenueUnchanged() public {
        _fundBoth();
        first.lose(30e6);
        metaVifi.lowerWatermarksForRaise(40e6);
        assertEq(metaVifi.aycMarked(address(first)), 70e6);
        assertEq(metaVifi.aycMarked(address(second)), CAP, "other losses do not lower a healthy venue");
    }

    /// @dev Three venues listed, funded and made to lose the given raw amounts
    function _threeVenuesLosing(uint256 lossFirst, uint256 lossSecond, uint256 lossThird)
        internal
        returns (FaultyAYCAdapter third)
    {
        third = new FaultyAYCAdapter(address(metaVifi), address(asset));
        asset.mint(address(metaVifi), CAP);
        _listLight(first);
        _listLight(second);
        _listLight(third);
        metaVifi.deployIdle(address(first), CAP);
        metaVifi.deployIdle(address(second), CAP);
        metaVifi.deployIdle(address(third), CAP);
        first.lose(lossFirst);
        second.lose(lossSecond);
        third.lose(lossThird);
    }

    /// @dev Three venues that each lose one raw unit share a write-down of two: shares round up, so the first two
    /// take one each and the third none.
    /// Killed by: rounding the shares down, which assigns nothing and leaves both units on the marks.
    function test_lowerWatermarksForRaise_threeEqualLossesShareAnOddWriteDownWithoutLosingAUnit() public {
        FaultyAYCAdapter third = _threeVenuesLosing(1, 1, 1);

        metaVifi.lowerWatermarksForRaise(2);

        assertEq(metaVifi.aycMarked(address(first)), CAP - 1, "the first venue takes its rounded-up share");
        assertEq(metaVifi.aycMarked(address(second)), CAP - 1, "the second takes the unit left");
        assertEq(metaVifi.aycMarked(address(third)), CAP, "the third finds nothing left to take");
    }

    /// @dev Losses of 10, 20 and 35 raw units and a write-down of 40: the exact shares are 6.15, 12.31 and 21.54.
    /// The first two round up to 7 and 13 and the third is capped by what is left, 20, so the marks fall by 40 in all.
    function test_lowerWatermarksForRaise_unevenLossesAreAssignedToTheUnit() public {
        FaultyAYCAdapter third = _threeVenuesLosing(10, 20, 35);

        metaVifi.lowerWatermarksForRaise(40);

        assertEq(metaVifi.aycMarked(address(first)), CAP - 7, "ceil(40 * 10 / 65)");
        assertEq(metaVifi.aycMarked(address(second)), CAP - 13, "ceil(40 * 20 / 65)");
        assertEq(metaVifi.aycMarked(address(third)), CAP - 20, "the rest, under its own ceil(40 * 35 / 65) = 22");
    }

    /// @dev For any three losses and any write-down, the marks fall by exactly the write-down (or by the whole loss
    /// when it is smaller), and no venue's mark falls by more than its rounded-up share or by more than its own
    /// loss.
    function test_fuzz_lowerWatermarksForRaise_theMarksFallByTheWholeAssignedAmount(
        uint256 lossFirst,
        uint256 lossSecond,
        uint256 lossThird,
        uint256 realized
    ) public {
        lossFirst = bound(lossFirst, 1, CAP - 1);
        lossSecond = bound(lossSecond, 1, CAP - 1);
        lossThird = bound(lossThird, 1, CAP - 1);
        FaultyAYCAdapter third = _threeVenuesLosing(lossFirst, lossSecond, lossThird);
        uint256 totalLoss = lossFirst + lossSecond + lossThird;
        realized = bound(realized, 1, totalLoss + 1e6);
        uint256 assigned = Math.min(realized, totalLoss);

        metaVifi.lowerWatermarksForRaise(realized);

        uint256 fellFirst = CAP - metaVifi.aycMarked(address(first));
        uint256 fellSecond = CAP - metaVifi.aycMarked(address(second));
        uint256 fellThird = CAP - metaVifi.aycMarked(address(third));
        assertEq(fellFirst + fellSecond + fellThird, assigned, "the marks fall by the whole assigned amount");
        assertGe(fellFirst, Math.mulDiv(assigned, lossFirst, totalLoss), "first: at least its floored share");
        assertLe(fellFirst, lossFirst, "first: never past its own loss");
        assertLe(fellFirst, Math.mulDiv(assigned, lossFirst, totalLoss, Math.Rounding.Ceil), "first: at most ceil");
        assertLe(fellSecond, lossSecond, "second: never past its own loss");
        assertLe(fellSecond, Math.mulDiv(assigned, lossSecond, totalLoss, Math.Rounding.Ceil), "second: at most ceil");
        assertLe(fellThird, lossThird, "third: never past its own loss");
        assertLe(fellThird, Math.mulDiv(assigned, lossThird, totalLoss, Math.Rounding.Ceil), "third: at most ceil");
    }

    function test_listAdapter_storesAndEmitsFixedAdmissionRows() public {
        DataTypes.AdmissionParams memory params =
            DataTypes.AdmissionParams(CAP, 500, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS);
        vm.expectEmit(true, false, false, true, address(metaVifi));
        emit IAYCRegistry.AdapterListed(address(first), params);
        metaVifi.listAdapter(address(first), params);
        _list(second, 0);
        assertEq(metaVifi.adapterCount(), 2);
        assertEq(metaVifi.adapters(0), address(first));
        assertEq(metaVifi.adapters(1), address(second));
        DataTypes.AdmissionParams memory stored = metaVifi.admissionParams(address(first));
        assertEq(stored.exposureCap, CAP);
        assertEq(stored.maxGainBps, 500);
        assertEq(stored.maxAge, 21 days);
    }

    function test_listAdapter_refusesZeroDuplicateAndCodelessAddresses() public {
        vm.expectRevert(Errors.AYC__ZeroAdapter.selector);
        metaVifi.listAdapter(
            address(0),
            DataTypes.AdmissionParams(CAP, 0, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS)
        );
        address noCode = makeAddr("no code");
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__AdapterHasNoCode.selector, noCode));
        metaVifi.listAdapter(
            noCode,
            DataTypes.AdmissionParams(CAP, 0, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS)
        );
        _list(first, CAP);
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__AlreadyListed.selector, address(first)));
        _list(first, CAP);
        assertEq(metaVifi.adapterCount(), 1);
    }

    function test_listAdapter_refusesWrongCoreWrongAssetAndAsynchronousVenue() public {
        FaultyAYCAdapter wrong = new FaultyAYCAdapter(address(this), address(asset));
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__WrongMetaVifi.selector, address(metaVifi), address(this)));
        _list(wrong, CAP);
        wrong = new FaultyAYCAdapter(address(metaVifi), address(0x1234));
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__WrongUsdc.selector, address(asset), address(0x1234)));
        _list(wrong, CAP);
        first.setSynchronous(false);
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__AsynchronousAdapter.selector, address(first)));
        _list(first, CAP);
        assertEq(metaVifi.adapterCount(), 0);
    }

    function test_listAdapter_refusesGainCeilingAboveRange() public {
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__GainCeilingOutOfRange.selector, 10_001));
        metaVifi.listAdapter(
            address(first),
            DataTypes.AdmissionParams(CAP, 10_001, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS)
        );
    }

    function test_listAdapter_acceptsMaxAgeBounds() public {
        metaVifi.listAdapter(
            address(first),
            DataTypes.AdmissionParams(CAP, 500, TEST_GAIN_RATE_BPS, 1 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS)
        );
        metaVifi.listAdapter(
            address(second),
            DataTypes.AdmissionParams(CAP, 500, TEST_GAIN_RATE_BPS, 30 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS)
        );
        assertEq(metaVifi.admissionParams(address(first)).maxAge, 1 days);
        assertEq(metaVifi.admissionParams(address(second)).maxAge, 30 days);
    }

    /// @dev The freeze window runs from the Curator's longest delay plus the write-down lead (4 days) to the pause
    /// maximum, both ends inclusive
    function test_listAdapter_refusesAFreezeWindowOutsideItsRange() public {
        vm.expectRevert(abi.encodeWithSelector(FREEZE_WINDOW_BELOW_FLOOR, 0, 4 days));
        metaVifi.listAdapter(
            address(first),
            DataTypes.AdmissionParams(CAP, 500, TEST_GAIN_RATE_BPS, 21 days, 0, TEST_READ_GAS, TEST_WRITE_GAS)
        );
        vm.expectRevert(abi.encodeWithSelector(FREEZE_WINDOW_BELOW_FLOOR, 4 days - 1, 4 days));
        metaVifi.listAdapter(
            address(first),
            DataTypes.AdmissionParams(CAP, 500, TEST_GAIN_RATE_BPS, 21 days, 4 days - 1, TEST_READ_GAS, TEST_WRITE_GAS)
        );
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__FreezeWindowOutOfRange.selector, 7 days + 1, 7 days));
        metaVifi.listAdapter(
            address(first),
            DataTypes.AdmissionParams(CAP, 500, TEST_GAIN_RATE_BPS, 21 days, 7 days + 1, TEST_READ_GAS, TEST_WRITE_GAS)
        );
        metaVifi.listAdapter(
            address(first),
            DataTypes.AdmissionParams(CAP, 500, TEST_GAIN_RATE_BPS, 21 days, 4 days, TEST_READ_GAS, TEST_WRITE_GAS)
        );
        metaVifi.listAdapter(
            address(second),
            DataTypes.AdmissionParams(CAP, 500, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS)
        );
        assertEq(metaVifi.admissionParams(address(first)).freezeWindow, 4 days);
        assertEq(metaVifi.admissionParams(address(second)).freezeWindow, 7 days);
    }

    function test_listAdapter_refusesMaxAgeOutsideRange() public {
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__MaxAgeOutOfRange.selector, 0));
        metaVifi.listAdapter(
            address(first),
            DataTypes.AdmissionParams(CAP, 500, TEST_GAIN_RATE_BPS, 0, 7 days, TEST_READ_GAS, TEST_WRITE_GAS)
        );
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__MaxAgeOutOfRange.selector, 1 days - 1));
        metaVifi.listAdapter(
            address(first),
            DataTypes.AdmissionParams(CAP, 500, TEST_GAIN_RATE_BPS, 1 days - 1, 7 days, TEST_READ_GAS, TEST_WRITE_GAS)
        );
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__MaxAgeOutOfRange.selector, 30 days + 1));
        metaVifi.listAdapter(
            address(first),
            DataTypes.AdmissionParams(CAP, 500, TEST_GAIN_RATE_BPS, 30 days + 1, 7 days, TEST_READ_GAS, TEST_WRITE_GAS)
        );
    }

    function test_read_treatsTheAgeBoundaryAsFreshAndFutureTimestampAsStale() public {
        vm.warp(100 days);
        _list(first, CAP);
        metaVifi.deployIdle(address(first), CAP);
        asset.mint(address(first), 10e6);

        first.setPriceUpdatedAt(block.timestamp - 21 days);
        assertEq(metaVifi.aycValue(), 110e6, "age equal to maxAge is fresh");

        first.setPriceUpdatedAt(block.timestamp - 21 days - 1);
        assertEq(metaVifi.aycValue(), CAP, "maxAge plus one is stale");

        first.setPriceUpdatedAt(block.timestamp + 1);
        assertEq(metaVifi.aycValue(), CAP, "a future timestamp is stale");
    }

    function test_frozenHeld_countsAStaleVenueWatermark() public {
        vm.warp(100 days);
        _list(first, CAP);
        metaVifi.deployIdle(address(first), CAP);
        first.setPriceUpdatedAt(block.timestamp - 21 days - 1);

        assertEq(metaVifi.frozenHeld(), CAP);
    }

    function test_frozenHeld_ignoresAnEmptyStaleVenue() public {
        vm.warp(100 days);
        _list(first, CAP);
        first.setPriceUpdatedAt(block.timestamp - 21 days - 1);

        assertEq(metaVifi.frozenHeld(), 0);
    }

    function test_frozenHeld_ignoresAFreshVenue() public {
        _list(first, CAP);
        metaVifi.deployIdle(address(first), CAP);

        assertEq(metaVifi.frozenHeld(), 0);
    }

    function test_frozenHeld_countsAnUnreadableVenueWatermark() public {
        _list(first, CAP);
        metaVifi.deployIdle(address(first), CAP);
        first.setUnreadable(true);

        assertEq(metaVifi.frozenHeld(), CAP);
    }

    function test_deployIdle_capUsesPrincipalAndRefusesCapPlusOne() public {
        _list(first, CAP);
        metaVifi.deployIdle(address(first), CAP);
        asset.mint(address(first), 10e6);
        assertEq(metaVifi.aycValue(), 110e6);
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__ExposureCapExceeded.selector, address(first), CAP, 1, CAP));
        metaVifi.deployIdle(address(first), 1);
        assertEq(first.principal(), CAP);
        assertEq(metaVifi.aycMarked(address(first)), CAP);
    }

    function test_deployIdle_zeroCapRetainsVenueAndDisablesEvenZeroDeposit() public {
        _list(first, 0);
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__ExposureCapExceeded.selector, address(first), 0, 0, 0));
        metaVifi.deployIdle(address(first), 0);
        assertEq(metaVifi.adapters(0), address(first));
        assertEq(metaVifi.aycValue(), 0);
    }

    function test_deployIdle_refusesAnUnlistedVenue() public {
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__NotListed.selector, address(first)));
        metaVifi.deployIdle(address(first), 1);
    }

    /*  delisting  */

    function test_delistAdapter_removesTheRowEmitsAndKeepsPaymentOrder() public {
        _list(first, CAP);
        _list(second, CAP);
        vm.expectEmit(true, false, false, false, address(metaVifi));
        emit IAYCRegistry.AdapterDelisted(address(first));
        metaVifi.delistAdapter(address(first));
        assertEq(metaVifi.adapterCount(), 1);
        assertEq(metaVifi.adapters(0), address(second), "the later venue moves up");
        DataTypes.AdmissionParams memory stored = metaVifi.admissionParams(address(first));
        assertEq(stored.exposureCap, 0, "the admission row is cleared");
        assertEq(stored.maxGainBps, 0);
        assertEq(stored.maxAge, 0);
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__NotListed.selector, address(first)));
        metaVifi.deployIdle(address(first), 1);
    }

    function test_delistAdapter_removesTheOnlyAndTheLastVenue() public {
        _list(first, CAP);
        metaVifi.delistAdapter(address(first));
        assertEq(metaVifi.adapterCount(), 0);
        _list(first, CAP);
        _list(second, CAP);
        metaVifi.delistAdapter(address(second));
        assertEq(metaVifi.adapterCount(), 1);
        assertEq(metaVifi.adapters(0), address(first));
    }

    function test_delistAdapter_refusesAnUnlistedVenue() public {
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__NotListed.selector, address(first)));
        metaVifi.delistAdapter(address(first));
    }

    function test_delistAdapter_refusesNonzeroPrincipalAlone() public {
        _list(first, CAP);
        metaVifi.deployIdle(address(first), CAP);
        metaVifi.setMarked(address(first), 0);
        first.lose(CAP);
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__VenueNotEmpty.selector, address(first), CAP, 0, 0));
        metaVifi.delistAdapter(address(first));
    }

    function test_delistAdapter_refusesNonzeroWatermarkAlone() public {
        _list(first, CAP);
        metaVifi.setMarked(address(first), 1);
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__VenueNotEmpty.selector, address(first), 0, 1, 0));
        metaVifi.delistAdapter(address(first));
    }

    /// @dev A funded venue fails all three checks at once. The valuation check alone cannot be
    /// isolated on `BaseAYCAdapter`, which reports zero value while its principal is zero, so a
    /// donation to an unfunded venue does not block delisting.
    function test_delistAdapter_refusesAFundedVenue() public {
        _fundBoth();
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__VenueNotEmpty.selector, address(first), CAP, CAP, CAP));
        metaVifi.delistAdapter(address(first));
        assertEq(metaVifi.adapterCount(), 2);
    }

    /// @dev A venue that holds a basis cannot be proven empty by a failed valuation read, so it is refused until
    /// its read works again
    function test_delistAdapter_refusesAnUnreadableVenueThatHoldsABasis() public {
        _fundBoth();
        first.setUnreadable(true);
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__UnreadableVenue.selector, address(first)));
        metaVifi.delistAdapter(address(first));
        assertEq(metaVifi.adapterCount(), 2);
    }

    /// @dev One raw unit of principal is a basis too, even with no watermark left
    function test_delistAdapter_refusesAnUnreadableVenueThatHoldsOneRawUnitOfPrincipal() public {
        _list(first, CAP);
        metaVifi.deployIdle(address(first), 1);
        metaVifi.setMarked(address(first), 0);
        assertEq(first.principal(), 1);
        first.setUnreadable(true);
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__UnreadableVenue.selector, address(first)));
        metaVifi.delistAdapter(address(first));
        assertEq(metaVifi.adapterCount(), 1);
    }

    /// @dev A zero principal with a watermark left behind is a position the core still counts, so it is refused
    function test_delistAdapter_refusesAnUnreadableVenueThatHoldsAWatermark() public {
        _list(first, CAP);
        metaVifi.setMarked(address(first), 1);
        first.setUnreadable(true);
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__UnreadableVenue.selector, address(first)));
        metaVifi.delistAdapter(address(first));
        assertEq(metaVifi.adapterCount(), 1);
    }

    /// @dev The rounding reserve does not excuse a watermark here: only a venue that reads zero with a basis, closed,
    /// retires with a small watermark, and an unreadable venue has to carry none
    function test_delistAdapter_refusesAnUnreadableVenueWhoseWatermarkIsWithinTheRoundingReserve() public {
        AycLibReserveHarness core =
            new AycLibReserveHarness(IERC20(address(asset)), DataTypes.RampParams(10_000, 10_000, 10_000, 0));
        FaultyAYCAdapter venue = new FaultyAYCAdapter(address(core), address(asset));
        core.listAdapter(
            address(venue),
            DataTypes.AdmissionParams(CAP, 2_000, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS)
        );
        core.setRoundingReserve(5);
        core.setMarked(address(venue), 3);
        venue.setUnreadable(true);
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__UnreadableVenue.selector, address(venue)));
        core.delistAdapter(address(venue));
        assertEq(core.adapterCount(), 1);
    }

    /// @dev An empty venue whose valuation read fails is removed and retired with nothing swept, so gifted value
    /// cannot hold its place. Its slot is reused, it is never listed again, and the Curator redeems the gift once
    /// the venue answers
    function test_delistAdapter_retiresAnEmptyVenueWhoseValuationFails() public {
        FaultyAYCAdapter third = new FaultyAYCAdapter(address(metaVifi), address(asset));
        FaultyAYCAdapter fourth = new FaultyAYCAdapter(address(metaVifi), address(asset));
        FaultyAYCAdapter fifth = new FaultyAYCAdapter(address(metaVifi), address(asset));
        _listLight(first);
        _listLight(second);
        _listLight(third);
        _listLight(fourth);
        uint256 gift = 5e6;
        asset.mint(address(first), gift);
        first.setUnreadable(true);
        uint256 idleBefore = asset.balanceOf(address(metaVifi));

        vm.expectEmit(true, false, false, false, address(metaVifi));
        emit IAYCRegistry.AdapterDelisted(address(first));
        vm.expectEmit(true, false, false, true, address(metaVifi));
        emit IAYCRegistry.AdapterRetired(address(first), 0);
        metaVifi.delistAdapter(address(first));

        assertEq(metaVifi.adapterCount(), 3, "the row left the registry");
        assertEq(metaVifi.adapters(0), address(second), "the listing order of the others holds");
        assertEq(asset.balanceOf(address(first)), gift, "nothing was swept");
        assertEq(asset.balanceOf(address(metaVifi)), idleBefore, "and the core received nothing");

        _listLight(fifth);
        assertEq(metaVifi.adapterCount(), 4, "the freed slot takes a new venue");
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__VenueRetired.selector, address(first)));
        _listLight(first);

        vm.expectRevert("FaultyAYCAdapter: unreadable");
        metaVifi.recoverRetiredVenue(address(first));
        first.setUnreadable(false);
        assertEq(metaVifi.recoverRetiredVenue(address(first)), gift, "the gift comes back once the venue answers");
        assertEq(asset.balanceOf(address(first)), 0);
        assertEq(asset.balanceOf(address(metaVifi)), idleBefore + gift);
    }

    /// @dev The venue's valuation read answers again, so the venue is delisted by the ordinary rules and swept
    function test_delistAdapter_sweepsAnEmptyVenueWhoseValuationAnswers() public {
        _list(first, CAP);
        asset.mint(address(first), 5e6);
        uint256 idleBefore = asset.balanceOf(address(metaVifi));
        metaVifi.delistAdapter(address(first));
        assertEq(asset.balanceOf(address(metaVifi)), idleBefore + 5e6, "swept to the core");
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__NotRetired.selector, address(first)));
        metaVifi.recoverRetiredVenue(address(first));
    }

    function test_delistAdapter_removesAnEmptyStaleVenue() public {
        vm.warp(100 days);
        _list(first, CAP);
        first.setPriceUpdatedAt(block.timestamp - 21 days - 1);
        metaVifi.delistAdapter(address(first));
        assertEq(metaVifi.adapterCount(), 0);
    }

    function test_delistAdapter_succeedsOnceFundUnwoundTheVenueAndLeavesTheOtherUntouched() public {
        _fundBoth();
        metaVifi.fund(CAP);
        assertEq(first.principal(), 0);
        assertEq(metaVifi.aycMarked(address(first)), 0);
        metaVifi.delistAdapter(address(first));
        assertEq(metaVifi.adapterCount(), 1);
        assertEq(metaVifi.adapters(0), address(second));
        assertEq(metaVifi.aycValue(), CAP, "the other venue's value is unchanged");
        assertEq(metaVifi.aycMarked(address(second)), CAP);
        assertEq(second.principal(), CAP);
        metaVifi.fund(2 * CAP);
        assertEq(asset.balanceOf(address(metaVifi)), 2 * CAP, "the other venue still pays");
    }

    /// @dev Every registry read skips a delisted venue: a balance or a failed read there changes
    /// nothing, and `fund` never calls it.
    function test_delistAdapter_removedVenueIsNotIteratedByAnyRegistryRead() public {
        _fundBoth();
        metaVifi.fund(CAP);
        metaVifi.delistAdapter(address(first));
        asset.mint(address(first), 7e6);
        assertEq(metaVifi.aycValue(), CAP);
        first.setUnreadable(true);
        (uint256 total, address[] memory failed) = metaVifi.aycStatus();
        assertEq(total, CAP);
        assertEq(failed.length, 0);
        (uint256 snapTotal, uint256[] memory values,) = metaVifi.snapshot();
        assertEq(snapTotal, CAP);
        assertEq(values.length, 1);
        first.setCannotPay(true);
        metaVifi.fund(CAP + CAP / 2);
        assertEq(asset.balanceOf(address(first)), 7e6, "fund did not touch the delisted venue");
        assertEq(second.principal(), CAP / 2, "the listed venue paid");
    }

    /// @dev A venue that returns has no watermark and no principal from its first life: it is
    /// treated as new, so a deposit books only its own amount.
    function test_delistAdapter_relistedVenueCarriesNoStaleWatermark() public {
        _list(first, CAP);
        metaVifi.deployIdle(address(first), CAP);
        metaVifi.fund(2 * CAP);
        metaVifi.delistAdapter(address(first));
        metaVifi.listAdapter(
            address(first),
            DataTypes.AdmissionParams(40e6, 500, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS)
        );
        assertEq(metaVifi.aycMarked(address(first)), 0);
        assertEq(metaVifi.admissionParams(address(first)).exposureCap, 40e6, "new row, not the old one");
        assertEq(metaVifi.adapters(0), address(first));
        metaVifi.deployIdle(address(first), 40e6);
        assertEq(metaVifi.aycMarked(address(first)), 40e6);
        assertEq(metaVifi.aycValue(), 40e6);
    }

    /*  delisting sweeps what the venue still holds  */

    /// @dev A full pull of a venue at its gain ceiling clears the basis on the capped value, so the
    /// value above the ceiling stays in the venue, where no read counts it. The delisting returns it
    /// to the core as idle USDC with the basis and the watermark still at zero.
    function test_delistAdapter_sweepsTheValueAboveTheCeilingToTheCore() public {
        _list(first, CAP);
        metaVifi.deployIdle(address(first), CAP);
        asset.mint(address(first), 50e6);
        assertEq(metaVifi.aycValue(), 120e6, "the venue reads at its ceiling, 100e6 plus 20%");

        metaVifi.fund(220e6);
        assertEq(first.principal(), 0, "the pull of the whole counted value clears the basis");
        assertEq(metaVifi.aycMarked(address(first)), 0);
        assertEq(asset.balanceOf(address(first)), 30e6, "and the value above the ceiling stays in the venue");
        assertEq(asset.balanceOf(address(metaVifi)), 220e6);

        metaVifi.delistAdapter(address(first));

        assertEq(asset.balanceOf(address(first)), 0, "the venue holds nothing");
        assertEq(asset.balanceOf(address(metaVifi)), 250e6, "the core's idle rose by the excess");
        assertEq(first.principal(), 0, "the basis is unchanged");
        assertEq(metaVifi.aycMarked(address(first)), 0, "and so is the watermark");
        assertEq(metaVifi.adapterCount(), 0);
    }

    function test_delistAdapter_sweepsATransferMadeAfterTheVenueWasEmptied() public {
        _list(first, CAP);
        metaVifi.deployIdle(address(first), CAP);
        metaVifi.fund(200e6);
        assertEq(asset.balanceOf(address(first)), 0);
        asset.mint(address(first), 7e6);

        metaVifi.delistAdapter(address(first));

        assertEq(asset.balanceOf(address(first)), 0);
        assertEq(asset.balanceOf(address(metaVifi)), 207e6);
    }

    /// @dev A venue that cannot redeem does not keep the delisting from going through: the venue leaves the
    /// registry and the other venue keeps its place, the value stays in the adapter, and listing the adapter
    /// again and delisting it once the venue can pay moves the value to the core.
    function test_delistAdapter_completesAndLeavesTheValueWhenTheSweepReverts() public {
        _list(first, CAP);
        _list(second, CAP);
        metaVifi.deployIdle(address(first), CAP);
        asset.mint(address(first), 50e6);
        metaVifi.fund(220e6);
        first.setSweepFails(true);

        metaVifi.delistAdapter(address(first));

        assertEq(metaVifi.adapterCount(), 1, "the venue is delisted");
        assertEq(metaVifi.adapters(0), address(second), "the other venue keeps its place");
        assertEq(metaVifi.admissionParams(address(first)).exposureCap, 0, "the row is gone");
        assertEq(asset.balanceOf(address(first)), 30e6, "the value stays in the adapter");

        first.setSweepFails(false);
        metaVifi.listAdapter(
            address(first),
            DataTypes.AdmissionParams(0, 2_000, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS)
        );
        metaVifi.delistAdapter(address(first));
        assertEq(metaVifi.adapterCount(), 1);
        assertEq(asset.balanceOf(address(first)), 0, "the second delisting sweeps it");
        assertEq(asset.balanceOf(address(metaVifi)), 250e6, "to the core");
    }

    /// @dev The core takes what a short venue pays: the delisting does not revert and no ledger is told
    /// of the shortfall, because the basis and the watermark are zero.
    function test_delistAdapter_takesWhatAShortVenuePays() public {
        _list(first, CAP);
        metaVifi.deployIdle(address(first), CAP);
        asset.mint(address(first), 50e6);
        metaVifi.fund(220e6);
        first.setSweepShortBy(2);

        metaVifi.delistAdapter(address(first));

        assertEq(asset.balanceOf(address(metaVifi)), 220e6 + 30e6 - 2, "the core received what the venue paid");
        assertEq(metaVifi.aycMarked(address(first)), 0);
        assertEq(metaVifi.adapterCount(), 0);
    }

    /// @dev Nothing reaches a delisted venue from the core, but listing it again and delisting it again sweeps
    /// what arrived in between.
    function test_delistAdapter_aTransferAfterTheDelistingIsSweptByTheNextDelisting() public {
        _list(first, CAP);
        metaVifi.deployIdle(address(first), CAP);
        metaVifi.fund(200e6);
        metaVifi.delistAdapter(address(first));
        asset.mint(address(first), 9e6);
        assertEq(asset.balanceOf(address(metaVifi)), 200e6, "the transfer is not swept by itself");

        _list(first, CAP);
        metaVifi.delistAdapter(address(first));

        assertEq(asset.balanceOf(address(first)), 0);
        assertEq(asset.balanceOf(address(metaVifi)), 209e6);
    }

    /// @dev The swept USDC is idle in the core and no venue's value, so a relisted venue starts with no
    /// allowance from it.
    function test_delistAdapter_sweptValueRenewsNoAllowanceOnRelisting() public {
        _list(first, CAP);
        metaVifi.deployIdle(address(first), CAP);
        asset.mint(address(first), 50e6);
        metaVifi.fund(220e6);
        metaVifi.delistAdapter(address(first));

        _list(first, CAP);

        assertEq(metaVifi.aycValue(), 0, "the relisted venue counts nothing");
        assertEq(metaVifi.aycMarked(address(first)), 0);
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
        metaVifi.deployIdle(address(first), CAP);

        first.setPriceUpdatedAt(block.timestamp + 1);
        vm.expectRevert(
            abi.encodeWithSelector(Errors.AYC__StaleVenue.selector, address(first), block.timestamp + 1, 21 days)
        );
        metaVifi.deployIdle(address(first), CAP);

        first.setPriceUpdatedAtUnreadable(true);
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__UnreadableVenue.selector, address(first)));
        metaVifi.deployIdle(address(first), CAP);
    }

    /// @dev A floored principal can reach zero on a pull below the whole value. The remaining
    /// watermark records the loss until a mark settles it.
    function test_fund_keepsTheWatermarkWhenTheFlooredPrincipalReachesZero() public {
        _list(first, CAP);
        metaVifi.deployIdle(address(first), 10);
        asset.mint(address(first), 1);
        metaVifi.setMarked(address(first), 12);
        assertEq(first.valuationInUSDC(), 11);

        metaVifi.fund(asset.balanceOf(address(metaVifi)) + 10);

        assertEq(first.principal(), 0);
        assertEq(metaVifi.aycMarked(address(first)), 1);
    }

    /// @dev The venue's unreadable zero position is counted at zero, while its remaining
    /// watermark stays until a mark books the loss. Delisting waits for that settlement.
    function test_fund_keepsTheWatermarkOfAVenueItEmpties() public {
        _list(first, CAP);
        metaVifi.deployIdle(address(first), CAP);
        first.lose(3e6);
        uint256 live = first.valuationInUSDC();
        assertEq(live, CAP - 3e6);

        metaVifi.fund(asset.balanceOf(address(metaVifi)) + live);

        assertEq(first.principal(), 0);
        assertEq(metaVifi.aycMarked(address(first)), 3e6);
        first.setUnreadable(true);
        assertEq(metaVifi.aycValue(), 0);
        assertEq(metaVifi.frozenHeld(), 0);
        first.setUnreadable(false);
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__VenueNotEmpty.selector, address(first), 0, 3e6, 0));
        metaVifi.delistAdapter(address(first));
    }

    function test_fund_keepsTheUnbookedLossWhenItEmptiesAVenue() public {
        _list(first, CAP);
        metaVifi.deployIdle(address(first), CAP);
        first.lose(3e6);
        uint256 live = first.valuationInUSDC();

        metaVifi.fund(asset.balanceOf(address(metaVifi)) + live);

        assertEq(first.principal(), 0);
        assertEq(metaVifi.aycMarked(address(first)), 3e6, "the next mark still has the loss to book");
    }

    function test_fund_carriesGainAboveTheWatermarkAcrossPartAndFullPulls() public {
        _list(first, CAP);
        metaVifi.deployIdle(address(first), CAP);
        asset.mint(address(first), 10e6);

        metaVifi.fund(asset.balanceOf(address(metaVifi)) + 105e6);
        assertEq(metaVifi.aycMarked(address(first)), 0);
        assertEq(metaVifi.pendingGain(), 5e6);

        metaVifi.fund(asset.balanceOf(address(metaVifi)) + 5e6);
        assertEq(first.principal(), 0);
        assertEq(metaVifi.pendingGain(), 10e6, "the emptied venue's gain is carried once");
    }

    function test_fund_doesNotCarryClosedVenueGain() public {
        _list(first, CAP);
        metaVifi.deployIdle(address(first), CAP);
        asset.mint(address(first), 10e6);
        metaVifi.stepAdapterCap(address(first), 0, AYC_KEEP_GAS_CAP, AYC_KEEP_GAS_CAP);

        metaVifi.fund(asset.balanceOf(address(metaVifi)) + 105e6);
        assertEq(metaVifi.pendingGain(), 0);
    }

    function test_fund_carriesOnlyGainInsideTheVenueCeiling() public {
        _list(first, CAP);
        metaVifi.deployIdle(address(first), CAP);
        asset.mint(address(first), 50e6);
        assertEq(first.valuationInUSDC(), 120e6);

        metaVifi.fund(asset.balanceOf(address(metaVifi)) + 110e6);
        assertEq(metaVifi.pendingGain(), 10e6);
        uint256 remaining = first.valuationInUSDC();
        metaVifi.fund(asset.balanceOf(address(metaVifi)) + remaining);
        assertApproxEqAbs(metaVifi.pendingGain(), 20e6, 1, "the value above the ceiling stays unbooked");
    }

    function test_fund_pullsInListingOrderAndStopsAtTheRequiredAmount() public {
        _fundBoth();
        metaVifi.fund(150e6);
        assertEq(asset.balanceOf(address(metaVifi)), 150e6);
        assertEq(first.principal(), 0);
        assertEq(second.principal(), 50e6);
        assertEq(metaVifi.aycMarked(address(first)), 0);
        assertEq(metaVifi.aycMarked(address(second)), 50e6);
    }

    /// @dev A venue's value is not what it can pay right now: a lending vault's withdrawal
    /// can revert above its own liquidity bound even though the position is worth more. Before
    /// the fix, a pull sized only by value (100) would hit that bound, revert whole, and skip
    /// the venue entirely -- `fund(120)` would then revert `Core__VenueCannotPay` even though 160 is
    /// really available between the two venues. The fix caps the pull by `withdrawableNow()`
    /// first, so the venue pays what it can and the rest is pulled from the next one.
    function test_fund_pullsPartialLiquidityBeforeMovingToTheNextVenue() public {
        _list(first, CAP);
        _list(second, CAP);
        metaVifi.deployIdle(address(first), CAP);
        metaVifi.deployIdle(address(second), CAP);
        first.setLiquidityCap(60e6);

        metaVifi.fund(120e6);

        assertEq(asset.balanceOf(address(metaVifi)), 120e6, "both venues' liquid portions were pulled");
        assertEq(first.principal(), 40e6, "first paid exactly its 60 of liquidity");
        assertEq(second.principal(), 40e6, "second paid the remaining 60");
        assertEq(metaVifi.aycMarked(address(first)), 40e6);
        assertEq(metaVifi.aycMarked(address(second)), 40e6);
    }

    /// @dev A failed `withdrawableNow` read must not block the pull: it is treated the same as
    /// a reported zero, "unknown", and the existing `withdrawExact` try/catch is still what
    /// decides whether the venue can actually pay. `first` answers `valuationInUSDC` normally
    /// here -- only its liquidity read fails -- so without the "unknown, don't cap" rule the
    /// pull would be capped at zero and the venue skipped even though it can pay in full.
    function test_fund_treatsAFailedLiquidityReadAsUnknownNotIlliquid() public {
        _fundBoth();
        first.setLiquidityUnreadable(true);
        metaVifi.fund(120e6);
        assertEq(asset.balanceOf(address(metaVifi)), 120e6, "first paid in full despite the failed liquidity read");
        assertEq(first.principal(), 0);
        assertEq(second.principal(), 80e6);
    }

    function test_fund_skipsUnreadableVenueAndReportsItsHeldValue() public {
        _fundBoth();
        first.setUnreadable(true);
        vm.expectEmit(true, false, false, true, address(metaVifi));
        emit IAYCRegistry.AdapterUnreadable(address(first), CAP);
        metaVifi.fund(80e6);
        assertEq(first.principal(), CAP);
        assertEq(second.principal(), 20e6);
        (uint256 value, address[] memory failed) = metaVifi.aycStatus();
        assertEq(value, 120e6);
        assertEq(failed.length, 1);
        assertEq(failed[0], address(first));
        (uint256 total, uint256[] memory values, bool[] memory readable) = metaVifi.snapshot();
        assertEq(total, value);
        assertEq(values[0], CAP);
        assertFalse(readable[0]);
        assertTrue(readable[1]);
    }

    function test_staleVenueUsesItsWatermarkEverywhereButFundStillPulls() public {
        vm.warp(100 days);
        _list(first, CAP);
        metaVifi.deployIdle(address(first), CAP);
        asset.mint(address(first), 10e6);
        first.setPriceUpdatedAt(block.timestamp - 21 days - 1);

        assertEq(metaVifi.aycValue(), CAP);
        (uint256 statusTotal, address[] memory silent) = metaVifi.aycStatus();
        assertEq(statusTotal, CAP);
        assertEq(silent.length, 1);
        assertEq(silent[0], address(first));
        (uint256 snapshotTotal, uint256[] memory values, bool[] memory readable) = metaVifi.snapshot();
        assertEq(snapshotTotal, CAP);
        assertEq(values[0], CAP);
        assertFalse(readable[0]);

        metaVifi.fund(150e6);
        assertEq(asset.balanceOf(address(metaVifi)), 150e6, "fund still pulled from the stale venue");
        assertEq(asset.balanceOf(address(first)), 60e6);
    }

    function test_priceUpdatedAtRevertMakesTheVenueSilent() public {
        _list(first, CAP);
        metaVifi.deployIdle(address(first), CAP);
        asset.mint(address(first), 10e6);
        first.setPriceUpdatedAtUnreadable(true);

        assertEq(metaVifi.aycValue(), CAP);
        (, address[] memory silent) = metaVifi.aycStatus();
        assertEq(silent.length, 1);
        assertEq(silent[0], address(first));
    }

    function test_fund_skipsVenueThatCannotPay() public {
        _fundBoth();
        first.setCannotPay(true);
        metaVifi.fund(80e6);
        assertEq(first.principal(), CAP);
        assertEq(second.principal(), 20e6);
    }

    function test_fund_rollsBackShortPaymentBeforeTryingNextVenue() public {
        _fundBoth();
        first.setShortPay(true);
        metaVifi.fund(80e6);
        assertEq(asset.balanceOf(address(first)), CAP);
        assertEq(first.principal(), CAP);
        assertEq(asset.balanceOf(address(metaVifi)), 80e6);
        assertEq(second.principal(), 20e6);
    }

    function test_fund_rollsBackPostPullReadFailureBeforeTryingNextVenue() public {
        _fundBoth();
        first.setFailAfterPull(true);
        metaVifi.fund(80e6);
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
                Errors.Core__VenueCannotPay.selector,
                CAP,
                150e6,
                hex"08c379a0" // the Error(string) selector, the first four bytes of the venue's revert
            )
        );
        metaVifi.fund(150e6);
        assertEq(asset.balanceOf(address(metaVifi)), 0);
        assertEq(first.principal(), CAP);
        assertEq(metaVifi.aycMarked(address(first)), CAP);
    }

    function test_fund_idleCashAvoidsVenueReads() public {
        _list(first, CAP);
        first.setUnreadable(true);
        metaVifi.fund(100e6);
        assertEq(asset.balanceOf(address(metaVifi)), 200e6);
    }

    function test_deployIdle_repeatedDepositsAndWithdrawalUseRemainingBasis() public {
        _list(first, CAP);
        metaVifi.deployIdle(address(first), 60e6);
        metaVifi.deployIdle(address(first), 40e6);
        asset.burn(address(metaVifi), 100e6);
        metaVifi.fund(25e6);
        assertEq(first.principal(), 75e6);
        metaVifi.deployIdle(address(first), 25e6);
        assertEq(first.principal(), CAP);
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__ExposureCapExceeded.selector, address(first), CAP, 1, CAP));
        metaVifi.deployIdle(address(first), 1);
    }

    function test_fuzz_deployIdle_capBoundary(uint96 capSeed, uint96 initialSeed) public {
        uint256 cap = bound(uint256(capSeed), 1, 200e6);
        uint256 initial = bound(uint256(initialSeed), 0, cap);
        _list(first, cap);
        metaVifi.deployIdle(address(first), initial);
        metaVifi.deployIdle(address(first), cap - initial);
        assertEq(first.principal(), cap);
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__ExposureCapExceeded.selector, address(first), cap, 1, cap));
        metaVifi.deployIdle(address(first), 1);
    }

    function test_deployIdle_refusesLossDuringDeposit() public {
        _list(first, 200e6);
        metaVifi.deployIdle(address(first), 100e6);
        first.setDepositLoss(120e6);
        vm.expectRevert(abi.encodeWithSelector(Errors.AYCAdapter__DepositFrictionExceeded.selector, 100e6, 120e6));
        metaVifi.deployIdle(address(first), 100e6);
        assertEq(metaVifi.aycMarked(address(first)), 100e6);
        assertEq(metaVifi.aycValue(), 100e6);
        assertEq(first.principal(), 100e6);
        assertEq(asset.balanceOf(address(metaVifi)), 100e6, "the refused deployment left the float alone");
    }

    /// @dev A deposit that lowers the venue's value: the fall is booked off the watermark and charged as friction.
    function test_deployIdle_booksAValueFallDuringDepositWithinTheBound() public {
        _list(first, 200e6);
        metaVifi.deployIdle(address(first), 100e6);
        first.setDepositLoss(2);
        assertEq(metaVifi.deployIdle(address(first), 1), 2, "one unit sent plus one unit of fall");
        assertEq(metaVifi.aycMarked(address(first)), 100e6 - 1);
        assertEq(first.principal(), 100e6 + 1);
    }

    function test_deployIdle_booksLossDuringDepositWithinTheBound() public {
        _list(first, 200e6);
        metaVifi.deployIdle(address(first), 100e6);
        first.setDepositLoss(2);
        assertEq(metaVifi.deployIdle(address(first), 100e6), 2);
        assertEq(metaVifi.aycMarked(address(first)), 200e6 - 2);
        assertEq(metaVifi.aycValue(), 200e6 - 2);
        assertEq(first.principal(), 200e6);
    }

    function test_fund_reportsWithdrawalFrictionAgainstOnlyThePayingVenue() public {
        _fundBoth();
        first.setWithdrawalLoss(2);
        assertEq(metaVifi.fund(80e6), 2);
        assertEq(asset.balanceOf(address(metaVifi)), 80e6);
        assertEq(metaVifi.aycMarked(address(first)), 20e6 - 2);
        assertEq(metaVifi.aycMarked(address(second)), CAP);
    }
}
