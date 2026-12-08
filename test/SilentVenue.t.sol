// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {TEST_GAIN_RATE_BPS, TEST_READ_GAS, TEST_WRITE_GAS} from "test/utils/AycCaps.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {aycValueOf, aycFrozenHeldOf} from "test/utils/AycViews.sol";
import {AycFixture} from "test/Ayc.t.sol";
import {TestSwapper} from "test/TestSwapper.sol";
import {FaultyAYCAdapter} from "test/utils/FaultyAYCAdapter.sol";
import {IAYCRegistry} from "src/interfaces/core/IAYCRegistry.sol";
import {MetaVifi, BUFFER_FLOOR_DIVISOR} from "src/MetaVifi.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";
import {Vm} from "@forge-std/Vm.sol";

/// @notice The Curator's write-down door on the keeper, written as an interface so that the suite compiles against
/// the code before it
interface IKeeperWriteDown {
    function writeDown(address venue, uint256 w, bytes32 evidence) external;
}

contract SilentVenueTest is AycFixture {
    struct StaleSourceSnapshot {
        uint256 held;
        uint256 expectedValue;
        uint256 maxDraw;
        uint256 reserved;
        uint256 backing;
        bool lossMarked;
    }

    uint256 internal constant VENUE_DEPOSIT = 10_000e6;
    // The shortest freeze window a listing admits. The error is written as a signature, so that the suite
    // compiles against the code before it.
    // The Curator's longest delay (3 days) plus the write-down lead (1 day).
    uint256 internal constant FREEZE_FLOOR = 4 days;
    bytes4 internal constant FREEZE_WINDOW_BELOW_FLOOR =
        bytes4(keccak256("AYC__FreezeWindowBelowFloor(uint256,uint256)"));
    uint256 internal constant RESERVE = 5_000e6;
    uint256 internal constant MANAGER_FEE = 1_000e6;
    uint256 internal constant AGE_WARN = 1_270_080;
    bytes32 internal constant ADAPTER_PRICE_AGING_TOPIC = keccak256("AdapterPriceAging(address,uint256,uint256)");

    FaultyAYCAdapter internal silent;
    TestSwapper internal swapper;

    function setUp() public override {
        super.setUp();
        silent = new FaultyAYCAdapter(address(meta), Addresses.USDC);
        _listAboveTheRamp(
            meta,
            address(silent),
            DataTypes.AdmissionParams(
                100_000e6, MAX_GAIN_BPS, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS
            )
        );
        swapper = new TestSwapper(Addresses.POOL_MANAGER, address(meta));
    }

    function _deployBothVenues() internal {
        meta.deployIdle(address(adapter), VENUE_DEPOSIT);
        meta.deployIdle(address(silent), VENUE_DEPOSIT);
    }

    function _reserveFloat() internal {
        vm.prank(lp);
        assertEq(meta.reserveFloat(RESERVE), RESERVE);
    }

    function _makeStale() internal {
        silent.setPriceUpdatedAt(block.timestamp - 21 days - 1);
    }

    function _prepareContraction(bytes32 id) internal returns (address holder, uint256 exitF) {
        holder = makeAddr("holder");
        fundUSDC(address(swapper), MINT_IN);
        uint256 ftOut = swapper.expansion(id, MINT_IN, holder);
        exitF = ftOut / 2;
        DataTypes.Currency memory c = meta.currency(id);
        vm.prank(holder);
        c.ft.transfer(address(swapper), exitF);
    }

    function _assertContractionPays(bytes32 id, address holder, uint256 exitF) internal {
        uint256 before = IERC20(Addresses.USDC).balanceOf(holder);
        uint256 paid = swapper.contraction(id, exitF, holder);
        assertGt(paid, 0);
        assertEq(IERC20(Addresses.USDC).balanceOf(holder) - before, paid);
    }

    function _assertNoAdapterPriceAging(Vm.Log[] memory logs) internal pure {
        for (uint256 i = 0; i < logs.length; i++) {
            assertTrue(logs[i].topics.length == 0 || logs[i].topics[0] != ADAPTER_PRICE_AGING_TOPIC);
        }
    }

    function test_deployIdle_refusesAStaleEmptyVenueUntilItsPriceIsFresh() public {
        _createNgn();
        _makeStale();

        vm.expectRevert(
            abi.encodeWithSelector(
                Errors.AYC__StaleVenue.selector, address(silent), block.timestamp - 21 days - 1, 21 days
            )
        );
        meta.deployIdle(address(silent), VENUE_DEPOSIT);
        assertEq(meta.aycMarked(address(silent)), 0);
        assertEq(aycFrozenHeldOf(meta), 0);

        silent.setPriceUpdatedAt(block.timestamp);
        meta.deployIdle(address(silent), VENUE_DEPOSIT);
        assertEq(meta.aycMarked(address(silent)), VENUE_DEPOSIT);
    }

    function test_futurePriceTimestamp_isSilentUntilItEqualsBlockTime() public {
        _createNgn();
        meta.deployIdle(address(silent), VENUE_DEPOSIT);
        uint256 watermark = meta.aycMarked(address(silent));

        silent.setPriceUpdatedAt(block.timestamp + 1);
        (, address[] memory unreadable,) = meta.aycStatus();
        assertEq(unreadable.length, 1);
        assertEq(unreadable[0], address(silent));
        assertEq(aycFrozenHeldOf(meta), watermark);

        silent.setPriceUpdatedAt(block.timestamp);
        (, unreadable,) = meta.aycStatus();
        assertEq(unreadable.length, 0);
        assertEq(aycFrozenHeldOf(meta), 0);
    }

    function test_priceAgeAtWarningBoundaryEmitsWhileTrusted() public {
        silent.setPriceUpdatedAt(block.timestamp - AGE_WARN);

        vm.expectEmit(true, false, false, true, address(meta));
        emit IAYCRegistry.AdapterPriceAging(address(silent), AGE_WARN, 21 days);
        keeper.markYield();

        assertEq(aycFrozenHeldOf(meta), 0);
        (, address[] memory unreadable,) = meta.aycStatus();
        assertEq(unreadable.length, 0);
    }

    function test_priceAgeBelowWarningBoundaryDoesNotEmit() public {
        silent.setPriceUpdatedAt(block.timestamp - AGE_WARN + 1);

        vm.recordLogs();
        keeper.markYield();
        _assertNoAdapterPriceAging(vm.getRecordedLogs());
    }

    function test_priceAgeAtMaxEmitsAndPastMaxIsUnreadable() public {
        _createNgn();
        meta.deployIdle(address(silent), VENUE_DEPOSIT);
        silent.setPriceUpdatedAt(block.timestamp - 21 days);

        vm.expectEmit(true, false, false, true, address(meta));
        emit IAYCRegistry.AdapterPriceAging(address(silent), 21 days, 21 days);
        keeper.markYield();
        assertEq(aycFrozenHeldOf(meta), 0);
        (, address[] memory unreadable,) = meta.aycStatus();
        assertEq(unreadable.length, 0);

        silent.setPriceUpdatedAt(block.timestamp - 21 days - 1);
        vm.recordLogs();
        vm.expectEmit(true, false, false, true, address(meta));
        emit IAYCRegistry.AdapterUnreadable(address(silent), VENUE_DEPOSIT);
        keeper.markYield();
        _assertNoAdapterPriceAging(vm.getRecordedLogs());
    }

    /// @dev The mark reads each venue's price time once, in `snapshot`, and the warning reuses it.
    function test_markYield_readsThePriceTimeOncePerVenue() public {
        silent.setPriceUpdatedAt(block.timestamp - AGE_WARN);

        vm.expectCall(address(silent), abi.encodeWithSelector(silent.priceUpdatedAt.selector), 1);
        keeper.markYield();
    }

    function test_freshVenuesDoNotEmitPriceAging() public {
        silent.setPriceUpdatedAt(block.timestamp);

        vm.recordLogs();
        keeper.markYield();
        _assertNoAdapterPriceAging(vm.getRecordedLogs());
    }

    function test_staleSource_holdsTheWatermarkEverywhere() public {
        bytes32 id = _createNgn();
        _deployBothVenues();
        _reserveFloat();

        StaleSourceSnapshot memory beforeState;
        beforeState.held = meta.aycMarked(address(silent));
        beforeState.expectedValue = adapter.valuationInUSDC() + beforeState.held;
        beforeState.maxDraw = meta.maxDraw();
        (beforeState.reserved, beforeState.backing, beforeState.lossMarked) = meta.vaultLiquidity();
        _makeStale();

        assertEq(aycValueOf(meta), beforeState.expectedValue);
        {
            (uint256 statusValue, address[] memory unreadable,) = meta.aycStatus();
            assertEq(statusValue, beforeState.expectedValue);
            assertEq(unreadable.length, 1);
            assertEq(unreadable[0], address(silent));
        }

        vm.expectEmit(true, false, false, true, address(meta));
        emit IAYCRegistry.AdapterUnreadable(address(silent), beforeState.held);
        assertEq(keeper.markYield(), 0);
        assertEq(meta.aycMarked(address(silent)), beforeState.held);
        assertEq(meta.maxDraw(), beforeState.maxDraw);
        {
            (uint256 reservedAfter, uint256 backingAfter, bool lossMarkedAfter) = meta.vaultLiquidity();
            assertEq(reservedAfter, beforeState.reserved);
            assertEq(backingAfter, beforeState.backing);
            assertEq(lossMarkedAfter, beforeState.lossMarked);
        }

        // Contraction pays at a fixed price, so the held watermark does not close it.
        assertEq(aycFrozenHeldOf(meta), beforeState.held);
        (address holder, uint256 exitF) = _prepareContraction(id);
        _assertContractionPays(id, holder, exitF);
    }

    function test_collapsedAsset_freshSource_booksTheLossAndLeavesTheGateOpen() public {
        bytes32 id = _createNgn();
        _deployBothVenues();
        uint256 held = meta.aycMarked(address(silent));
        uint256 floatBefore = meta.aU();
        silent.lose(VENUE_DEPOSIT);

        assertEq(silent.valuationInUSDC(), 0);
        assertEq(keeper.markYield(), 0);
        assertEq(meta.aycMarked(address(silent)), 0);
        assertEq(meta.aU(), floatBefore - held);
        assertEq(aycFrozenHeldOf(meta), 0);

        (address holder, uint256 exitF) = _prepareContraction(id);
        _assertContractionPays(id, holder, exitF);
    }

    function test_collapsedAsset_frozenSource_cannotBeRevivedByADonation() public {
        _createNgn();
        _deployBothVenues();
        uint256 held = meta.aycMarked(address(silent));
        silent.lose(VENUE_DEPOSIT);
        _makeStale();

        uint256 valueBefore = aycValueOf(meta);
        assertEq(valueBefore, adapter.valuationInUSDC() + held);
        assertEq(aycFrozenHeldOf(meta), held);

        uint256 donation = silent.principal() * 2;
        fundUSDC(address(silent), donation);
        assertEq(aycValueOf(meta), valueBefore);
        assertEq(aycFrozenHeldOf(meta), held);

        silent.setPriceUpdatedAt(block.timestamp);
        uint256 principal = silent.principal();
        uint256 ceiling = principal + principal * MAX_GAIN_BPS / 10_000;
        assertEq(aycValueOf(meta), adapter.valuationInUSDC() + ceiling);
        assertEq(aycFrozenHeldOf(meta), 0);
    }

    /// @dev Covers a reverting valuation read and a stale price.
    function test_everyCauseOfSilence_isTreatedTheSame() public {
        _createNgn();
        _deployBothVenues();
        _reserveFloat();

        uint256 held = meta.aycMarked(address(silent));
        uint256 expectedValue = adapter.valuationInUSDC() + held;
        uint256 expectedFloat = meta.aU();
        uint256 expectedMaxDraw = meta.maxDraw();
        (uint256 expectedReserved, uint256 expectedBacking, bool expectedLossMarked) = meta.vaultLiquidity();

        for (uint256 cause = 0; cause < 2; cause++) {
            uint256 snapshot = vm.snapshotState();
            if (cause == 0) silent.setUnreadable(true);
            else _makeStale();

            assertEq(aycValueOf(meta), expectedValue);
            vm.expectEmit(true, false, false, true, address(meta));
            emit IAYCRegistry.AdapterUnreadable(address(silent), held);
            assertEq(keeper.markYield(), 0);
            assertEq(meta.aycMarked(address(silent)), held);
            assertEq(meta.aU(), expectedFloat);
            assertEq(meta.maxDraw(), expectedMaxDraw);
            (uint256 reserved, uint256 backing, bool lossMarked) = meta.vaultLiquidity();
            assertEq(reserved, expectedReserved);
            assertEq(backing, expectedBacking);
            assertEq(lossMarked, expectedLossMarked);

            assertTrue(vm.revertToState(snapshot));
        }
    }

    function test_drawFloat_stillPaysFromTheOtherVenueWhileOneIsSilent() public {
        // Listing order is payment order. Relisting puts the healthy venue after the silent one,
        // so `fund` tries the silent venue first.
        DataTypes.AdmissionParams memory healthyParams = meta.admissionParams(address(adapter));
        meta.delistAdapter(address(adapter));
        // A relisting meets the ramp's initial bound, so the unbounded cap becomes a finite one.
        healthyParams.exposureCap = OPEN_CAP;
        _listAboveTheRamp(meta, address(adapter), healthyParams);

        _createNgn();
        meta.deployIdle(address(silent), VENUE_DEPOSIT);
        // The buffer floor stays idle, so the draw pays that much from idle USDC before it pulls from the venue.
        meta.deployIdle(address(adapter), _idle() - meta.navL() / BUFFER_FLOOR_DIVISOR);
        uint256 keptIdle = _idle();
        uint256 held = meta.aycMarked(address(silent));
        uint256 silentBalance = IERC20(Addresses.USDC).balanceOf(address(silent));
        uint256 healthyMarkedBefore = meta.aycMarked(address(adapter));
        uint256 floatBefore = meta.aU();
        uint256 lpBalanceBefore = IERC20(Addresses.USDC).balanceOf(lp);
        uint256 draw = meta.maxDraw() / 2;
        silent.setUnreadable(true);

        vm.expectEmit(true, false, false, true, address(meta));
        emit IAYCRegistry.AdapterUnreadable(address(silent), held);
        vm.prank(lp);
        meta.drawFloat(draw);

        uint256 healthyConsumed = healthyMarkedBefore - meta.aycMarked(address(adapter));
        assertEq(IERC20(Addresses.USDC).balanceOf(lp) - lpBalanceBefore, draw);
        assertEq(meta.aycMarked(address(silent)), held);
        assertEq(IERC20(Addresses.USDC).balanceOf(address(silent)), silentBalance);
        assertGe(healthyConsumed, draw - keptIdle);
        assertEq(meta.aU(), floatBefore - healthyConsumed - keptIdle);

        uint256 floatAfterDraw = meta.aU();
        _fillFloat(MANAGER_FEE);
        assertEq(meta.aU(), floatAfterDraw + MANAGER_FEE);
        assertEq(aycFrozenHeldOf(meta), held);
    }

    /// @dev The freeze counts from the first mark that sees the silence, a later mark does not
    /// restart it, and it ends on its own after `freezeWindow`. The venue is still silent after.
    function test_freezeWindow_endsAfterTheWindowFromTheFirstSilentMark() public {
        _createNgn();
        meta.deployIdle(address(silent), VENUE_DEPOSIT);
        uint256 held = meta.aycMarked(address(silent));
        _makeStale();
        assertEq(aycFrozenHeldOf(meta), held, "no mark has seen the silence yet");

        keeper.markYield();
        uint256 start = block.timestamp;
        vm.warp(start + 7 days - 1);
        keeper.markYield();
        assertEq(aycFrozenHeldOf(meta), held);

        vm.warp(start + 7 days);
        _refreshSusdsRho();
        assertEq(aycFrozenHeldOf(meta), 0);
        (, address[] memory unreadable,) = meta.aycStatus();
        assertEq(unreadable.length, 1);
        assertEq(unreadable[0], address(silent));
    }

    /// @dev A venue that recovers and goes silent again with no mark in between would reuse the
    /// expired stamp and get no freeze. A trusted read in `deployIdle` clears it, as a mark does.
    function test_deployIdle_trustedReadClearsAnExpiredClock() public {
        _createNgn();
        meta.deployIdle(address(silent), VENUE_DEPOSIT);
        uint256 start = vm.getBlockTimestamp();
        _makeStale();
        keeper.markYield();
        vm.warp(start + 7 days);
        assertEq(aycFrozenHeldOf(meta), 0, "the first window is over");

        silent.setPriceUpdatedAt(start + 7 days);
        meta.deployIdle(address(silent), VENUE_DEPOSIT);
        uint256 held = meta.aycMarked(address(silent));
        silent.setPriceUpdatedAt(start + 7 days - 21 days - 1);
        assertEq(aycFrozenHeldOf(meta), held, "the new silence freezes");
    }

    /// @dev Times come from `vm.getBlockTimestamp()`: under `via_ir`, `block.timestamp` read after
    /// `vm.warp` in the same test can return the time before the warp.
    function test_freshRead_clearsTheClockAndANewSilenceStartsAgain() public {
        _createNgn();
        meta.deployIdle(address(silent), VENUE_DEPOSIT);
        uint256 held = meta.aycMarked(address(silent));
        uint256 start = vm.getBlockTimestamp();
        _makeStale();
        keeper.markYield();
        vm.warp(start + 7 days);
        assertEq(aycFrozenHeldOf(meta), 0);

        silent.setPriceUpdatedAt(start + 7 days);
        keeper.markYield();
        silent.setPriceUpdatedAt(start + 7 days - 21 days - 1);
        assertEq(aycFrozenHeldOf(meta), held, "a new silence freezes again");
        keeper.markYield();
        vm.warp(start + 14 days - 1);
        assertEq(aycFrozenHeldOf(meta), held);
    }

    /// @dev A freeze shorter than the Curator's longest delay plus the write-down lead would reopen the price
    /// doors at a silent venue's watermark before a write-down scheduled at the start of the silence can land
    function test_listAdapter_refusesAFreezeWindowBelowTheCuratorCeiling() public {
        meta.delistAdapter(address(adapter));
        FaultyAYCAdapter venue = new FaultyAYCAdapter(address(meta), Addresses.USDC);
        vm.expectRevert(abi.encodeWithSelector(FREEZE_WINDOW_BELOW_FLOOR, 0, FREEZE_FLOOR));
        meta.listAdapter(
            address(venue),
            DataTypes.AdmissionParams(
                100_000e6, MAX_GAIN_BPS, TEST_GAIN_RATE_BPS, 21 days, 0, TEST_READ_GAS, TEST_WRITE_GAS
            )
        );
        vm.expectRevert(abi.encodeWithSelector(FREEZE_WINDOW_BELOW_FLOOR, FREEZE_FLOOR - 1, FREEZE_FLOOR));
        meta.listAdapter(
            address(venue),
            DataTypes.AdmissionParams(
                100_000e6, MAX_GAIN_BPS, TEST_GAIN_RATE_BPS, 21 days, FREEZE_FLOOR - 1, TEST_READ_GAS, TEST_WRITE_GAS
            )
        );

        _listAboveTheRamp(
            meta,
            address(venue),
            DataTypes.AdmissionParams(
                100_000e6, MAX_GAIN_BPS, TEST_GAIN_RATE_BPS, 21 days, FREEZE_FLOOR, TEST_READ_GAS, TEST_WRITE_GAS
            )
        );
        assertEq(meta.admissionParams(address(venue)).freezeWindow, FREEZE_FLOOR);
    }

    function test_listAdapter_refusesAFreezeWindowAboveThePauseCeiling() public {
        meta.delistAdapter(address(adapter));
        FaultyAYCAdapter venue = new FaultyAYCAdapter(address(meta), Addresses.USDC);
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__FreezeWindowOutOfRange.selector, 7 days + 1, 7 days));
        meta.listAdapter(
            address(venue),
            DataTypes.AdmissionParams(
                100_000e6, MAX_GAIN_BPS, TEST_GAIN_RATE_BPS, 21 days, 7 days + 1, TEST_READ_GAS, TEST_WRITE_GAS
            )
        );

        _listAboveTheRamp(
            meta,
            address(venue),
            DataTypes.AdmissionParams(
                100_000e6, MAX_GAIN_BPS, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS
            )
        );
        assertEq(meta.admissionParams(address(venue)).freezeWindow, 7 days);
    }

    /// @dev A fall that unrecognized gain covers keeps the venue's watermark above its last trusted read. While the
    /// venue is silent that gap counts as backing, so a later loss on another venue, up to the gap, is absorbed
    /// and never booked. A write-down to the last trusted read removes the gap: the same later loss then books
    /// at once, past the slack the donation really leaves.
    function test_writeDown_toTheLastTrustedRead_makesALaterLossOnAnotherVenueBookAtOnce() public {
        _createNgn();
        // The venue set stays at two, so one mark fits the transaction with either venue's caps doubled.
        meta.delistAdapter(address(adapter));
        FaultyAYCAdapter other = new FaultyAYCAdapter(address(meta), Addresses.USDC);
        _listAboveTheRamp(
            meta,
            address(other),
            DataTypes.AdmissionParams(
                100_000e6, MAX_GAIN_BPS, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS
            )
        );
        meta.deployIdle(address(silent), VENUE_DEPOSIT);
        meta.deployIdle(address(other), VENUE_DEPOSIT);
        uint256 donation = 3_000e6;
        uint256 gap = 1_000e6;
        uint256 laterLoss = 2_500e6;
        fundUSDC(address(meta), IERC20(Addresses.USDC).balanceOf(address(meta)) + donation);

        // The fall is inside the donation, so it books nothing and the watermark stays where it was.
        silent.lose(gap);
        assertEq(keeper.markYield(), 0);
        assertEq(meta.aycMarked(address(silent)), VENUE_DEPOSIT, "the watermark is above the last trusted read");
        silent.setUnreadable(true);
        keeper.markYield();
        vm.warp(vm.getBlockTimestamp() + 7 days);
        _refreshSusdsRho();
        uint256 lastTrustedRead = VENUE_DEPOSIT - gap;

        uint256 snapshot = vm.snapshotState();
        uint256 floatBefore = meta.aU();

        // Without the write-down the gap hides the later loss.
        other.lose(laterLoss);
        keeper.markYield();
        assertEq(meta.aU(), floatBefore, "the later loss is absorbed by the gap and the donation");
        assertTrue(vm.revertToState(snapshot));

        IKeeperWriteDown(address(keeper)).writeDown(address(silent), lastTrustedRead, bytes32(0));
        assertEq(meta.aU(), floatBefore, "the write-down itself books nothing, the donation covers the gap");
        assertEq(meta.aycMarked(address(silent)), lastTrustedRead);

        other.lose(laterLoss);
        keeper.markYield();
        assertEq(floatBefore - meta.aU(), laterLoss - (donation - gap), "the later loss books at once, past the slack");
    }
}
