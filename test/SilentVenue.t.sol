// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {AycFixture} from "test/Ayc.t.sol";
import {TestSwapper} from "test/TestSwapper.sol";
import {FaultyAYCAdapter} from "test/utils/FaultyAYCAdapter.sol";
import {IMetaVifi} from "src/interfaces/IMetaVifi.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {Addresses} from "src/utils/Addresses.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";
import {Vm} from "@forge-std/Vm.sol";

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
    uint256 internal constant RESERVE = 5_000e6;
    uint256 internal constant MANAGER_FEE = 1_000e6;
    uint256 internal constant AGE_WARN = 1_270_080;
    bytes32 internal constant ADAPTER_PRICE_AGING_TOPIC = keccak256("AdapterPriceAging(address,uint256,uint256)");

    FaultyAYCAdapter internal silent;
    TestSwapper internal swapper;

    function setUp() public override {
        super.setUp();
        silent = new FaultyAYCAdapter(address(meta), Addresses.USDC);
        meta.listAdapter(address(silent), DataTypes.AdmissionParams(100_000e6, MAX_GAIN_BPS, 21 days));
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
        MetaVifi.Currency memory c = meta.currency(id);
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

        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__UnreadableVenue.selector, address(silent)));
        meta.deployIdle(address(silent), VENUE_DEPOSIT);
        assertEq(meta.aycMarked(address(silent)), 0);
        assertEq(meta.aycSilentHeld(), 0);

        silent.setPriceUpdatedAt(block.timestamp);
        meta.deployIdle(address(silent), VENUE_DEPOSIT);
        assertEq(meta.aycMarked(address(silent)), VENUE_DEPOSIT);
    }

    function test_futurePriceTimestamp_isSilentUntilItEqualsBlockTime() public {
        _createNgn();
        meta.deployIdle(address(silent), VENUE_DEPOSIT);
        uint256 watermark = meta.aycMarked(address(silent));

        silent.setPriceUpdatedAt(block.timestamp + 1);
        (, address[] memory unreadable) = meta.aycStatus();
        assertEq(unreadable.length, 1);
        assertEq(unreadable[0], address(silent));
        assertEq(meta.aycSilentHeld(), watermark);

        silent.setPriceUpdatedAt(block.timestamp);
        (, unreadable) = meta.aycStatus();
        assertEq(unreadable.length, 0);
        assertEq(meta.aycSilentHeld(), 0);
    }

    function test_priceAgeAtWarningBoundaryEmitsWhileTrusted() public {
        silent.setPriceUpdatedAt(block.timestamp - AGE_WARN);

        vm.expectEmit(true, false, false, true, address(meta));
        emit IMetaVifi.AdapterPriceAging(address(silent), AGE_WARN, 21 days);
        keeper.markYield();

        assertEq(meta.aycSilentHeld(), 0);
        (, address[] memory unreadable) = meta.aycStatus();
        assertEq(unreadable.length, 0);
    }

    function test_priceAgeBelowWarningBoundaryDoesNotEmit() public {
        silent.setPriceUpdatedAt(block.timestamp - AGE_WARN + 1);

        vm.recordLogs();
        keeper.markYield();
        _assertNoAdapterPriceAging(vm.getRecordedLogs());
    }

    function test_priceAgeAtMaxEmitsAndPastMaxIsUnreadable() public {
        silent.setPriceUpdatedAt(block.timestamp - 21 days);

        vm.expectEmit(true, false, false, true, address(meta));
        emit IMetaVifi.AdapterPriceAging(address(silent), 21 days, 21 days);
        keeper.markYield();
        assertEq(meta.aycSilentHeld(), 0);
        (, address[] memory unreadable) = meta.aycStatus();
        assertEq(unreadable.length, 0);

        silent.setPriceUpdatedAt(block.timestamp - 21 days - 1);
        vm.recordLogs();
        vm.expectEmit(true, false, false, true, address(meta));
        emit IMetaVifi.AdapterUnreadable(address(silent), 0);
        keeper.markYield();
        _assertNoAdapterPriceAging(vm.getRecordedLogs());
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

        assertEq(meta.aycValue(), beforeState.expectedValue);
        {
            (uint256 statusValue, address[] memory unreadable) = meta.aycStatus();
            assertEq(statusValue, beforeState.expectedValue);
            assertEq(unreadable.length, 1);
            assertEq(unreadable[0], address(silent));
        }

        vm.expectEmit(true, false, false, true, address(meta));
        emit IMetaVifi.AdapterUnreadable(address(silent), beforeState.held);
        assertEq(keeper.markYield(), 0);
        assertEq(meta.aycMarked(address(silent)), beforeState.held);
        assertEq(meta.maxDraw(), beforeState.maxDraw);
        {
            (uint256 reservedAfter, uint256 backingAfter, bool lossMarkedAfter) = meta.vaultLiquidity();
            assertEq(reservedAfter, beforeState.reserved);
            assertEq(backingAfter, beforeState.backing);
            assertEq(lossMarkedAfter, beforeState.lossMarked);
        }

        (address holder, uint256 exitF) = _prepareContraction(id);
        vm.expectRevert(
            _viaVARQ(meta, id, abi.encodeWithSelector(Errors.AYC__SilentVenueHeld.selector, beforeState.held))
        );
        swapper.contraction(id, exitF, holder);

        silent.setPriceUpdatedAt(block.timestamp);
        {
            (, address[] memory unreadable) = meta.aycStatus();
            assertEq(unreadable.length, 0);
        }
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
        assertEq(meta.aycSilentHeld(), 0);

        (address holder, uint256 exitF) = _prepareContraction(id);
        _assertContractionPays(id, holder, exitF);
    }

    function test_collapsedAsset_frozenSource_cannotBeRevivedByADonation() public {
        bytes32 id = _createNgn();
        _deployBothVenues();
        vm.prank(lp);
        meta.accrueManagerFee(MANAGER_FEE);
        uint256 held = meta.aycMarked(address(silent));
        silent.lose(VENUE_DEPOSIT);
        _makeStale();

        uint256 valueBefore = meta.aycValue();
        assertEq(valueBefore, adapter.valuationInUSDC() + held);
        assertEq(meta.aycSilentHeld(), held);

        uint256 donation = silent.principal() * 2;
        fundUSDC(address(silent), donation);
        assertEq(meta.aycValue(), valueBefore);
        assertEq(meta.aycSilentHeld(), held);

        (address holder, uint256 exitF) = _prepareContraction(id);
        vm.expectRevert(_viaVARQ(meta, id, abi.encodeWithSelector(Errors.AYC__SilentVenueHeld.selector, held)));
        swapper.contraction(id, exitF, holder);
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__SilentVenueHeld.selector, held));
        meta.collectManagerFee(address(this), MANAGER_FEE);

        silent.setPriceUpdatedAt(block.timestamp);
        uint256 principal = silent.principal();
        uint256 ceiling = principal + principal * MAX_GAIN_BPS / 10_000;
        assertEq(meta.aycValue(), adapter.valuationInUSDC() + ceiling);
        assertEq(meta.aycSilentHeld(), 0);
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

            assertEq(meta.aycValue(), expectedValue);
            vm.expectEmit(true, false, false, true, address(meta));
            emit IMetaVifi.AdapterUnreadable(address(silent), held);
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
        meta.listAdapter(address(adapter), healthyParams);

        _createNgn();
        meta.deployIdle(address(silent), VENUE_DEPOSIT);
        meta.deployIdle(address(adapter), _idle());
        uint256 held = meta.aycMarked(address(silent));
        uint256 silentBalance = IERC20(Addresses.USDC).balanceOf(address(silent));
        uint256 healthyMarkedBefore = meta.aycMarked(address(adapter));
        uint256 floatBefore = meta.aU();
        uint256 lpBalanceBefore = IERC20(Addresses.USDC).balanceOf(lp);
        uint256 draw = meta.maxDraw() / 2;
        silent.setUnreadable(true);

        vm.expectEmit(true, false, false, true, address(meta));
        emit IMetaVifi.AdapterUnreadable(address(silent), held);
        vm.prank(lp);
        meta.drawFloat(draw);

        uint256 healthyConsumed = healthyMarkedBefore - meta.aycMarked(address(adapter));
        assertEq(IERC20(Addresses.USDC).balanceOf(lp) - lpBalanceBefore, draw);
        assertEq(meta.aycMarked(address(silent)), held);
        assertEq(IERC20(Addresses.USDC).balanceOf(address(silent)), silentBalance);
        assertGe(healthyConsumed, draw);
        assertEq(meta.aU(), floatBefore - healthyConsumed);

        uint256 floatAfterDraw = meta.aU();
        _fillFloat(MANAGER_FEE);
        assertEq(meta.aU(), floatAfterDraw + MANAGER_FEE);
        assertEq(meta.aycSilentHeld(), held);
    }
}
