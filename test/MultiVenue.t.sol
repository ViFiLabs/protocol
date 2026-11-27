// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {AYC_READ_GAS_MIN, AYC_WRITE_GAS_MIN} from "src/interfaces/IBaseAYCAdapter.sol";
import {AycFixture} from "test/Ayc.t.sol";
import {aycValueOf} from "test/utils/AycViews.sol";
import {FaultyAYCAdapter} from "test/utils/FaultyAYCAdapter.sol";
import {ERC4626Adapter} from "src/ayc/ERC4626Adapter.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Addresses} from "src/utils/Addresses.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

contract MultiVenueTest is AycFixture {
    FaultyAYCAdapter internal first;
    FaultyAYCAdapter internal second;

    function setUp() public override {
        super.setUp();
        // Two default-cap venues are the most the registry admits, so the fixture's Sky venue leaves
        meta.delistAdapter(address(adapter));
        first = new FaultyAYCAdapter(address(meta), Addresses.USDC);
        second = new FaultyAYCAdapter(address(meta), Addresses.USDC);
        _listAboveTheRamp(
            meta,
            address(first),
            DataTypes.AdmissionParams(100_000e6, MAX_GAIN_BPS, 21 days, 7 days, AYC_READ_GAS_MIN, AYC_WRITE_GAS_MIN)
        );
        _listAboveTheRamp(
            meta,
            address(second),
            DataTypes.AdmissionParams(100_000e6, MAX_GAIN_BPS, 21 days, 7 days, AYC_READ_GAS_MIN, AYC_WRITE_GAS_MIN)
        );
    }

    function _deployBoth() internal {
        meta.deployIdle(address(first), 10_000e6);
        meta.deployIdle(address(second), 10_000e6);
    }

    function _gain(FaultyAYCAdapter venue, uint256 amount) internal {
        fundUSDC(address(venue), IERC20(Addresses.USDC).balanceOf(address(venue)) + amount);
    }

    function test_markYield_twoVenuesCreditEachLiveEscrowAndOwnWatermarks() public {
        bytes32 a = _createNgn();
        bytes32 b = _createCurrency("GHS", PROVISION_2);
        _deployBoth();
        uint256 aBefore = meta.currency(a).sU;
        uint256 bBefore = meta.currency(b).sU;
        uint256 escrowA = aBefore + meta.currency(a).hU;
        uint256 escrowB = bBefore + meta.currency(b).hU;
        _gain(first, 1_000e6);
        _gain(second, 2_000e6);
        uint256 credited = keeper.markYield();
        assertApproxEqAbs(credited, 3_000e6, 4);
        assertApproxEqAbs(meta.currency(a).sU - aBefore, 3_000e6 * escrowA / (escrowA + escrowB), 2);
        assertApproxEqAbs(meta.currency(b).sU - bBefore, 3_000e6 * escrowB / (escrowA + escrowB), 2);
        assertApproxEqAbs(meta.aycMarked(address(first)), 11_000e6, 2);
        assertApproxEqAbs(meta.aycMarked(address(second)), 12_000e6, 2);
        _assertBackingCoversBuckets(_ids(a, b), "after two gains");
        assertLe(keeper.markYield(), 2, "a second mark can book only rounding dust");
    }

    function test_markYield_limitsEachLossToItsOwnVenue() public {
        bytes32 id = _createNgn();
        _deployBoth();
        uint256 beforeAU = meta.aU();
        first.lose(1_000e6);
        second.lose(3_000e6);
        assertEq(keeper.markYield(), 0);
        assertEq(meta.aU(), beforeAU - 4_000e6);
        assertEq(meta.aycMarked(address(first)), 9_000e6);
        assertEq(meta.aycMarked(address(second)), 7_000e6);
        _assertBackingCoversBuckets(_ids(id), "after separate losses");
        keeper.markYield();
        assertEq(meta.aU(), beforeAU - 4_000e6);
    }

    function _gainOffsetsLoss(bool gainFirst) internal {
        bytes32 id = _createNgn();
        _deployBoth();
        FaultyAYCAdapter winner = gainFirst ? first : second;
        FaultyAYCAdapter loser = gainFirst ? second : first;
        uint256 beforeAU = meta.aU();
        uint256 beforeSU = meta.currency(id).sU;
        _gain(winner, 1_000e6);
        loser.lose(500e6);
        assertEq(keeper.markYield(), 500e6);
        assertEq(meta.aU(), beforeAU, "combined backing absorbs the loss first");
        assertEq(meta.currency(id).sU, beforeSU + 500e6);
        assertEq(meta.aycMarked(address(winner)), 10_500e6);
        assertEq(meta.aycMarked(address(loser)), 10_000e6, "loss in slack does not change the mark");
        assertEq(keeper.markYield(), 0, "the offset gain cannot be booked twice");
        _gain(loser, 500e6);
        assertEq(keeper.markYield(), 500e6, "recovery releases the remaining gain");
        _assertBackingCoversBuckets(_ids(id), "after offset and recovery");
    }

    function test_markYield_gainThenLossUsesCombinedBacking() public {
        _gainOffsetsLoss(true);
    }

    function test_markYield_lossThenGainUsesCombinedBacking() public {
        _gainOffsetsLoss(false);
    }

    /// @dev An unreadable venue's held mark is evidence for a loss (nothing was booked out, so
    /// nothing may be booked back) but not for a gain: a gain pays out of `sU`, where
    /// claimants can take it, and the held mark could be stale in either direction. So the
    /// gain stays deferred, as slack, for as long as any venue is unreadable -- see
    /// `test_markYield_unreadableVenueCanRecoverAndBookItsOwnGain` for it booking once every
    /// venue reads again.
    function test_markYield_unreadableVenueHoldsItsMarkAndDefersAnotherVenuesGain() public {
        bytes32 id = _createNgn();
        _deployBoth();
        first.setUnreadable(true);
        _gain(second, 1_000e6);
        assertEq(keeper.markYield(), 0, "a gain cannot be approved while any venue is unreadable");
        assertEq(meta.aycMarked(address(first)), 10_000e6);
        assertEq(meta.aycMarked(address(second)), 10_000e6, "second's gain stays deferred, not booked");
        (uint256 total, address[] memory unreadable,) = meta.aycStatus();
        assertEq(total, 21_000e6, "the real total is still reported -- only booking is deferred");
        assertEq(unreadable.length, 1);
        assertEq(unreadable[0], address(first));
        _assertBackingCoversBuckets(_ids(id), "with a held valuation");
    }

    function test_aycValue_sumsPinnedSkyAndMorphoPositions() public {
        _fillFloat(100_000e6);
        meta.delistAdapter(address(first));
        meta.delistAdapter(address(second));
        _listAboveTheRamp(
            meta,
            address(adapter),
            DataTypes.AdmissionParams(50_000e6, MAX_GAIN_BPS, 21 days, 7 days, AYC_READ_GAS_MIN, AYC_WRITE_GAS_MIN)
        );
        ERC4626Adapter morpho = new ERC4626Adapter(address(meta), Addresses.USDC, Addresses.MORPHO_PRIME_USDC);
        _listAboveTheRamp(
            meta,
            address(morpho),
            DataTypes.AdmissionParams(50_000e6, MAX_GAIN_BPS, 21 days, 7 days, AYC_READ_GAS_MIN, AYC_WRITE_GAS_MIN)
        );
        meta.deployIdle(address(adapter), 30_000e6);
        meta.deployIdle(address(morpho), 30_000e6);
        assertEq(aycValueOf(meta), adapter.valuationInUSDC() + morpho.valuationInUSDC());
        vm.prank(lp);
        meta.drawFloat(90_000e6);
        assertEq(IERC20(Addresses.USDC).balanceOf(lp), 90_000e6);
        assertEq(adapter.valuationInUSDC(), 0, "first listed funded venue was exhausted");
        assertGt(morpho.valuationInUSDC(), 0, "next venue paid the remainder");
    }

    function test_markYield_unreadableVenueCanRecoverAndBookItsOwnGain() public {
        _createNgn();
        _deployBoth();
        _gain(first, 1_000e6);
        _gain(second, 1_000e6);
        first.setUnreadable(true);
        assertEq(keeper.markYield(), 0, "second's real gain defers while first is unreadable");
        assertEq(meta.aycMarked(address(first)), 10_000e6);
        assertEq(meta.aycMarked(address(second)), 10_000e6, "deferred, not lost");
        first.setUnreadable(false);
        assertEq(keeper.markYield(), 2_000e6, "both venues' gains book once every venue reads again");
        assertEq(meta.aycMarked(address(first)), 11_000e6);
        assertEq(meta.aycMarked(address(second)), 11_000e6);
        assertEq(keeper.markYield(), 0);
        (, address[] memory failed,) = meta.aycStatus();
        assertEq(failed.length, 0);
    }

    function test_markYield_fullLossAbsorptionInCombinedSlackLeavesMarksUnchanged() public {
        bytes32 id = _createNgn();
        _deployBoth();
        _gain(first, 1_000e6);
        second.lose(1_000e6);
        uint256 beforeAU = meta.aU();
        assertEq(keeper.markYield(), 0);
        assertEq(meta.aU(), beforeAU);
        assertEq(meta.aycMarked(address(first)), 10_000e6);
        assertEq(meta.aycMarked(address(second)), 10_000e6);
        _assertBackingCoversBuckets(_ids(id), "with fully offset loss");
    }

    /// @dev A delisted venue stops being marked, valued and funded, and the venues that stay keep
    /// their own watermarks and their own gains. The delisted venue is unfunded, so it can leave.
    function test_delistAdapter_leavesTheOtherVenuesAccountingUnaffected() public {
        bytes32 id = _createNgn();
        meta.deployIdle(address(first), 10_000e6);
        meta.delistAdapter(address(second));
        assertEq(meta.adapterCount(), 1, "first remains");
        _gain(second, 5_000e6);
        second.setUnreadable(true);
        _gain(first, 1_000e6);
        assertEq(aycValueOf(meta), 10_000e6 + 1_000e6, "no delisted venue term");
        (, address[] memory unreadable,) = meta.aycStatus();
        assertEq(unreadable.length, 0, "an unreadable delisted venue is not reported");
        assertApproxEqAbs(keeper.markYield(), 1_000e6, 4, "only the listed venue's gain books");
        assertApproxEqAbs(meta.aycMarked(address(first)), 11_000e6, 2);
        assertEq(meta.aycMarked(address(second)), 0);
        _assertBackingCoversBuckets(_ids(id), "after delisting one venue");
    }
}
