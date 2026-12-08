// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {TEST_GAIN_RATE_BPS, TEST_READ_GAS, TEST_WRITE_GAS} from "test/utils/AycCaps.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {ForkFixture} from "test/ForkFixture.sol";
import {deployableIdleOf} from "test/utils/AycViews.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {BaseAYCAdapter} from "src/ayc/BaseAYCAdapter.sol";
import {ERC4626Adapter} from "src/ayc/ERC4626Adapter.sol";
import {SusdsAdapter} from "src/ayc/SusdsAdapter.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";

/// @notice The two launch venues on the pinned Base fork: how a payout that leaves one raw unit in sUSDS is retired, and
/// that a pull from either venue shows no gain the watermark misses, so the carry of a gain recognised inside a
/// withdrawal changes nothing for them
contract AYCLaunchVenuesForkTest is ForkFixture {
    uint256 internal constant FLOAT = 50_000e6;
    uint256 internal constant MAX_PREMIUM_BPS = 2_000;
    uint256 internal constant PULL = 10_000e6;
    // The error is written as a signature, so that the suite compiles against the code before it.
    bytes4 internal constant VENUE_RETIRED = bytes4(keccak256("AYC__VenueRetired(address)"));

    IERC20 internal constant USDC_TOKEN = IERC20(Addresses.USDC);
    MetaVifi internal meta;

    function setUp() public override {
        super.setUp();
        meta = _deployGovernedCore(RR_MAX);
        meta.setVault(address(this));
        fundUSDC(address(this), FLOAT);
        USDC_TOKEN.approve(address(meta), type(uint256).max);
        meta.putFloat(FLOAT);
        meta.setKeeper(address(this));
    }

    function _list(address venue) internal {
        meta.listAdapter(
            venue,
            DataTypes.AdmissionParams(
                type(uint256).max, 2_000, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS
            )
        );
    }

    /// @dev A payout that leaves one raw unit of the venue's counted value behind: the basis stays at one and the
    /// venue then reads zero
    function test_susds_anHonestPayoutThatLeavesOneUnitRetiresTheRow() public {
        SusdsAdapter venue =
            new SusdsAdapter(address(meta), Addresses.USDC, Addresses.SUSDS, Addresses.PSM3, MAX_PREMIUM_BPS);
        _list(address(venue));
        meta.deployIdle(address(venue), deployableIdleOf(meta));
        uint256 live = venue.valuationInUSDC();
        meta.drawFloat(USDC_TOKEN.balanceOf(address(meta)) + live - 1);
        meta.markYield();
        assertEq(venue.principal(), 1, "one raw unit of basis is left");
        assertEq(venue.valuationInUSDC(), 0, "and the venue reads zero");
        assertEq(meta.aycMarked(address(venue)), 0);

        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__VenueNotEmpty.selector, address(venue), 1, 0, 0));
        meta.delistAdapter(address(venue)); // open: the ordinary rule still holds

        meta.stepAdapterCap(address(venue), 0, 0, 0);
        meta.delistAdapter(address(venue));
        assertEq(meta.adapterCount(), 0, "the row is gone");
        assertEq(venue.principal(), 1, "its basis stays in the adapter");

        vm.expectRevert(abi.encodeWithSelector(VENUE_RETIRED, address(venue)));
        meta.listAdapter(
            address(venue),
            DataTypes.AdmissionParams(0, 2_000, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS)
        );
    }

    /// @dev One pull after a wait, then the watermark and the valuation read together hold the whole gain the venue
    /// showed before it, to the rounding of the read, and nothing is carried
    function _pullShowsNoHiddenGain(BaseAYCAdapter venue, uint256 wait) internal {
        meta.deployIdle(address(venue), deployableIdleOf(meta));
        uint256 watermarkBefore = meta.aycMarked(address(venue));
        vm.warp(block.timestamp + wait);
        uint256 liveBefore = venue.valuationInUSDC();
        uint256 gainBefore = liveBefore > watermarkBefore ? liveBefore - watermarkBefore : 0;

        meta.drawFloat(USDC_TOKEN.balanceOf(address(meta)) + PULL);

        uint256 watermarkAfter = meta.aycMarked(address(venue));
        uint256 liveAfter = venue.valuationInUSDC();
        uint256 visible = liveAfter > watermarkAfter ? liveAfter - watermarkAfter : 0;
        assertEq(meta.pendingGain(), 0, "nothing is carried");
        assertApproxEqAbs(visible, gainBefore, 2, "the whole gain stays visible over the watermark");
    }

    function test_prime_aPullShowsNoHiddenGain() public {
        ERC4626Adapter venue = new ERC4626Adapter(address(meta), Addresses.USDC, Addresses.MORPHO_PRIME_USDC);
        _list(address(venue));
        _pullShowsNoHiddenGain(venue, 7 days);
    }

    function test_susds_aPullShowsNoHiddenGain() public {
        SusdsAdapter venue =
            new SusdsAdapter(address(meta), Addresses.USDC, Addresses.SUSDS, Addresses.PSM3, MAX_PREMIUM_BPS);
        _list(address(venue));
        _pullShowsNoHiddenGain(venue, 7 days);
    }
}
