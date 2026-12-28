// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {TEST_GAIN_RATE_BPS, TEST_READ_GAS, TEST_WRITE_GAS} from "test/utils/AycCaps.sol";
import {Test} from "@forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {BaseAYCAdapter} from "src/ayc/BaseAYCAdapter.sol";
import {IAYCRegistry} from "src/interfaces/core/IAYCRegistry.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";
import {AycLibHarness} from "test/utils/AycLibHarness.sol";
import {AdapterAssetMock} from "test/utils/BaseAYCAdapterHarness.sol";
import {FaultyAYCAdapter} from "test/utils/FaultyAYCAdapter.sol";
import {ShortReturnVenue} from "test/utils/ShortReturnVenue.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {CoreStateLib} from "src/lib/CoreStateLib.sol";

using CoreStateLib for MetaVifi;

/// @notice A venue that answers a call successfully with less than one word of return data is treated as a
/// venue that reverted its read: silent, and never able to revert the caller through that read.
contract AycLibShortReturnTest is Test {
    AdapterAssetMock internal asset;
    AycLibHarness internal metaVifi;
    ShortReturnVenue internal short;
    BaseAYCAdapter internal first;
    FaultyAYCAdapter internal second;
    uint256 internal constant CAP = 100e6;

    function setUp() public {
        asset = new AdapterAssetMock();
        metaVifi = new AycLibHarness(IERC20(address(asset)), DataTypes.RampParams(10_000, 10_000, 10_000, 0));
        short = new ShortReturnVenue(address(new FaultyAYCAdapter(address(metaVifi), address(asset))));
        first = BaseAYCAdapter(address(short));
        // The implementation's storage defaults do not reach the forwarding venue's own storage.
        FaultyAYCAdapter(address(short)).setSynchronous(true);
        FaultyAYCAdapter(address(short)).setLiquidityCap(type(uint256).max);
        second = new FaultyAYCAdapter(address(metaVifi), address(asset));
        asset.mint(address(metaVifi), 200e6);
    }

    function _list(address venue) internal {
        metaVifi.listAdapter(
            venue,
            DataTypes.AdmissionParams(CAP, 2_000, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS)
        );
    }

    function _fundBoth() internal {
        _list(address(first));
        _list(address(second));
        metaVifi.deployIdle(address(first), CAP);
        metaVifi.deployIdle(address(second), CAP);
    }

    /// @dev Every length below one word, 0 and 31 included.
    function _length(uint256 seed) internal pure returns (uint256) {
        return bound(seed, 0, 31);
    }

    function _assertSilentAtItsWatermark() internal view {
        assertEq(metaVifi.aycValue(), 2 * CAP, "the silent venue counts at its watermark");
        (uint256 total, address[] memory unreadable) = metaVifi.aycStatus();
        assertEq(total, 2 * CAP);
        assertEq(unreadable.length, 1);
        assertEq(unreadable[0], address(first));
        (, uint256[] memory values, bool[] memory readable) = metaVifi.snapshot();
        assertEq(values[0], CAP);
        assertFalse(readable[0]);
        assertTrue(readable[1]);
    }

    /// @dev Unoptimized, 1,000 runs took 1.61 seconds, so the default profile is capped at 64.
    /// forge-config: default.fuzz.runs = 64
    function test_fuzz_shortValuation_isSilentOnEveryRead(uint256 seed) public {
        _fundBoth();
        short.setShort(BaseAYCAdapter.valuationInUSDC.selector, _length(seed), true);

        _assertSilentAtItsWatermark();
        metaVifi.markYield();
        assertEq(metaVifi.aycMarked(address(first)), CAP, "the mark skips the silent venue");
        assertGt(metaVifi.silentSince(address(first)), 0, "and starts its silence");
    }

    /// @dev Unoptimized, 1,000 runs took 1.64 seconds, so the default profile is capped at 64.
    /// forge-config: default.fuzz.runs = 64
    function test_fuzz_shortPriceTime_isSilentOnEveryRead(uint256 seed) public {
        _fundBoth();
        short.setShort(BaseAYCAdapter.priceUpdatedAt.selector, _length(seed), true);

        _assertSilentAtItsWatermark();
        metaVifi.markYield();
        assertEq(metaVifi.aycMarked(address(first)), CAP);
    }

    /// @dev An empty venue whose valuation is silent counts as zero only when its principal read answers.
    /// @dev Unoptimized, 1,000 runs took 0.39 seconds, so the default profile is capped at 64.
    /// forge-config: default.fuzz.runs = 64
    function test_fuzz_shortPrincipal_doesNotProveAnEmptyVenue(uint256 seed) public {
        _list(address(first));
        short.setShort(BaseAYCAdapter.valuationInUSDC.selector, _length(seed), true);
        (, address[] memory unreadable) = metaVifi.aycStatus();
        assertEq(unreadable.length, 0, "principal answers zero, so the venue is empty");

        short.setShort(first.principal.selector, _length(seed), true);
        (, unreadable) = metaVifi.aycStatus();
        assertEq(unreadable.length, 1, "no principal answer, so the venue stays silent");
        assertEq(unreadable[0], address(first));
    }

    /// @dev Unoptimized, 1,000 runs took 1.25 seconds, so the default profile is capped at 64.
    /// forge-config: default.fuzz.runs = 64
    function test_fuzz_shortValuation_refusesDeployAndDelistOfAFundedVenue(uint256 seed) public {
        _fundBoth();
        short.setShort(BaseAYCAdapter.valuationInUSDC.selector, _length(seed), true);

        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__UnreadableVenue.selector, address(first)));
        metaVifi.deployIdle(address(first), CAP);
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__UnreadableVenue.selector, address(first)));
        metaVifi.delistAdapter(address(first));
        assertEq(metaVifi.adapterCount(), 2);
    }

    /// @dev An empty venue whose valuation is short is removed when its principal answers, and refused when it does not
    /// @dev Unoptimized, 1,000 runs took 0.58 seconds, so the default profile is capped at 64.
    /// forge-config: default.fuzz.runs = 64
    function test_fuzz_shortValuation_retiresAnEmptyVenueOnlyWhenItsPrincipalAnswers(uint256 seed) public {
        _list(address(first));
        short.setShort(BaseAYCAdapter.valuationInUSDC.selector, _length(seed), true);
        short.setShort(first.principal.selector, _length(seed >> 8), true);

        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__UnreadableVenue.selector, address(first)));
        metaVifi.deployIdle(address(first), CAP);
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__UnreadableVenue.selector, address(first)));
        metaVifi.delistAdapter(address(first));
        assertEq(metaVifi.adapterCount(), 1, "a principal that does not answer proves nothing");

        short.setShort(first.principal.selector, 0, false);
        metaVifi.delistAdapter(address(first));
        assertEq(metaVifi.adapterCount(), 0, "a principal that answers zero proves the venue empty");
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__VenueRetired.selector, address(first)));
        _list(address(first));
    }

    /// @dev Unoptimized, 1,000 runs took 0.53 seconds, so the default profile is capped at 64.
    /// forge-config: default.fuzz.runs = 64
    function test_fuzz_shortValuation_delistsAnEmptyVenueOnceItAnswers(uint256 seed) public {
        _list(address(first));
        short.setShort(BaseAYCAdapter.valuationInUSDC.selector, _length(seed), true);
        short.setShort(first.principal.selector, _length(seed >> 8), true);
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__UnreadableVenue.selector, address(first)));
        metaVifi.delistAdapter(address(first));

        short.setShort(BaseAYCAdapter.valuationInUSDC.selector, 0, false);
        short.setShort(first.principal.selector, 0, false);
        metaVifi.delistAdapter(address(first));
        assertEq(metaVifi.adapterCount(), 0);
        assertEq(asset.balanceOf(address(first)), 0);
    }

    /// @dev Unoptimized, 1,000 runs took 1.31 seconds, so the default profile is capped at 64.
    /// forge-config: default.fuzz.runs = 64
    function test_fuzz_fund_skipsAVenueWithAShortValuation(uint256 seed) public {
        _fundBoth();
        short.setShort(BaseAYCAdapter.valuationInUSDC.selector, _length(seed), true);

        vm.expectEmit(true, false, false, true, address(metaVifi));
        emit IAYCRegistry.AdapterUnreadable(address(first), CAP);
        metaVifi.fund(80e6);
        assertEq(first.principal(), CAP);
        assertEq(second.principal(), 20e6);
    }

    /// @dev A short liquidity report is unknown, so the pull is not capped by it and still pays.
    /// @dev Unoptimized, 1,000 runs took 1.27 seconds, so the default profile is capped at 64.
    /// forge-config: default.fuzz.runs = 64
    function test_fuzz_fund_pullsDespiteAShortLiquidityReport(uint256 seed) public {
        _fundBoth();
        short.setShort(BaseAYCAdapter.withdrawableNow.selector, _length(seed), true);

        metaVifi.fund(80e6);
        assertEq(asset.balanceOf(address(metaVifi)), 80e6);
        assertEq(first.principal(), 20e6);
        assertEq(second.principal(), CAP);
    }
}
