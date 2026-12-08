// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {TEST_GAIN_RATE_BPS, TEST_READ_GAS, TEST_WRITE_GAS} from "test/utils/AycCaps.sol";
import {console} from "@forge-std/console.sol";
import {Deploy} from "script/helpers/Deploy.sol";
import {ForkFixture} from "test/ForkFixture.sol";
import {deployableIdleOf} from "test/utils/AycViews.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ERC4626Adapter} from "src/ayc/ERC4626Adapter.sol";
import {SusdsAdapter} from "src/ayc/SusdsAdapter.sol";
import {IAYCRegistry} from "src/interfaces/core/IAYCRegistry.sol";
import {IBaseAYCAdapter} from "src/interfaces/IBaseAYCAdapter.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC4626} from "@openzeppelin/contracts/interfaces/IERC4626.sol";
import {IPSM3} from "@spark/interfaces/IPSM3.sol";

/// @notice The real core, a real venue and the real USDC on a Base fork. With a zero gain ceiling the first unit
/// of yield is above it, so a full pull of the counted value clears the basis and leaves that yield in the venue.
/// The delisting returns it to the core, which is the inverse of the Cyfrin #12 proof of concept: the venue holds
/// nothing, the core's idle rose by the excess, and the basis, the watermark and NAV are unchanged.
contract AYCSweepForkTest is ForkFixture {
    uint256 internal constant ZERO_GAIN_BPS = 0;
    uint256 internal constant MAX_PREMIUM_BPS = 2_000;
    uint256 internal constant PRINCIPAL = 50_000e6;
    uint256 internal constant EXCESS = 5_000e6;
    // The venue's own floor-roundings on the deposit, the pull and the redemption
    uint256 internal constant ROUNDING = 6;

    // What the deployment put into the venue: the float less the buffer floor, which stays idle
    uint256 internal deployed;

    IERC20 internal constant USDC_TOKEN = IERC20(Addresses.USDC);

    MetaVifi internal meta;

    function setUp() public override {
        super.setUp();
        meta = _deployGovernedCore(RR_MAX);
        // One address holds every role in the suite's fixture; the core's vault is this contract
        meta.setVault(address(this));
        fundUSDC(address(this), PRINCIPAL);
        USDC_TOKEN.approve(address(meta), type(uint256).max);
        meta.putFloat(PRINCIPAL);
    }

    function _list(address venue) internal {
        meta.listAdapter(
            venue,
            DataTypes.AdmissionParams(
                type(uint256).max, ZERO_GAIN_BPS, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS
            )
        );
    }

    /// @dev The Allocator deploys the float. The venue already holds the donation, which the capped valuation
    /// does not count, so the deposit books its full amount and the float keeps all of it. The buffer floor
    /// stays idle, so the venue takes the float less that floor
    function _deploy(address venue) internal {
        deployed = deployableIdleOf(meta);
        assertEq(deployed, PRINCIPAL - PRINCIPAL / 100, "the venue takes the float less the one percent floor");
        meta.deployIdle(venue, deployed);
    }

    /// @dev The vault draws the whole counted value, the pull that empties a venue at its ceiling
    function _pullTheCountedValue(address venue) internal {
        uint256 live = IBaseAYCAdapter(venue).valuationInUSDC();
        assertEq(live, deployed, "a zero ceiling caps the venue at its basis");
        // The draw spends the idle buffer floor first, so it asks for that on top of the counted value
        meta.drawFloat(live + USDC_TOKEN.balanceOf(address(meta)));
        assertEq(IBaseAYCAdapter(venue).principal(), 0, "the pull cleared the basis");
        assertEq(meta.aycMarked(venue), 0, "and the watermark");
        assertEq(IBaseAYCAdapter(venue).valuationInUSDC(), 0, "so no read counts what the venue still holds");
    }

    function _delistAndCheck(address venue) internal {
        uint256 idleBefore = USDC_TOKEN.balanceOf(address(meta));
        uint256 navBefore = meta.nav();
        uint256 aUBefore = meta.aU();

        vm.expectEmit(true, false, false, false, address(meta));
        emit IAYCRegistry.AdapterSwept(venue, 0);
        meta.delistAdapter(venue);

        assertApproxEqAbs(USDC_TOKEN.balanceOf(address(meta)) - idleBefore, EXCESS, ROUNDING, "idle rose by the excess");
        assertEq(IBaseAYCAdapter(venue).principal(), 0, "the basis is unchanged");
        assertEq(meta.aycMarked(venue), 0, "the watermark is unchanged");
        assertEq(meta.nav(), navBefore, "the swept USDC is unbooked");
        assertEq(meta.aU(), aUBefore, "and the float ledger did not move");
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__NotListed.selector, venue));
        meta.deployIdle(venue, 1);
    }

    /// @dev An sUSDS venue with the excess left in it after the full pull
    function _strandSusds() internal returns (SusdsAdapter adapter) {
        adapter = new SusdsAdapter(address(meta), Addresses.USDC, Addresses.SUSDS, Addresses.PSM3, MAX_PREMIUM_BPS);
        _list(address(adapter));
        fundUSDC(address(this), EXCESS);
        USDC_TOKEN.approve(Addresses.PSM3, EXCESS);
        IPSM3(Addresses.PSM3).swapExactIn(Addresses.USDC, Addresses.SUSDS, EXCESS, 0, address(adapter), 0);
        _deploy(address(adapter));

        _pullTheCountedValue(address(adapter));
        uint256 stranded = IPSM3(Addresses.PSM3)
            .previewSwapExactIn(Addresses.SUSDS, Addresses.USDC, IERC20(Addresses.SUSDS).balanceOf(address(adapter)));
        assertApproxEqAbs(stranded, EXCESS, ROUNDING, "the excess stayed in the venue");
    }

    /// @dev A Morpho Prime venue with the excess left in it after the full pull
    function _strandPrime() internal returns (ERC4626Adapter adapter) {
        adapter = new ERC4626Adapter(address(meta), Addresses.USDC, Addresses.MORPHO_PRIME_USDC);
        _list(address(adapter));
        address donor = makeAddr("donor");
        fundUSDC(donor, EXCESS);
        vm.startPrank(donor);
        USDC_TOKEN.approve(Addresses.MORPHO_PRIME_USDC, EXCESS);
        IERC4626(Addresses.MORPHO_PRIME_USDC).deposit(EXCESS, address(adapter));
        vm.stopPrank();
        _deploy(address(adapter));

        _pullTheCountedValue(address(adapter));
        assertGt(IERC20(Addresses.MORPHO_PRIME_USDC).balanceOf(address(adapter)), 0, "the excess stayed in the venue");
    }

    function test_delistAdapter_sweepsTheExcessOfTheSusdsVenue() public {
        SusdsAdapter adapter = _strandSusds();

        _delistAndCheck(address(adapter));
        assertEq(IERC20(Addresses.SUSDS).balanceOf(address(adapter)), 0, "the venue holds no sUSDS");
    }

    function test_delistAdapter_sweepsTheExcessOfTheMorphoPrimeVenue() public {
        ERC4626Adapter adapter = _strandPrime();

        _delistAndCheck(address(adapter));
        assertEq(IERC20(Addresses.MORPHO_PRIME_USDC).balanceOf(address(adapter)), 0, "the venue holds no shares");
    }

    /// @dev The gas the core's call to `sweep` uses in the adapter's own frame, cold, as a delisting makes it, and the
    /// launch write cap the floor of a delisting is built from
    function _sweepUse(address venue, address underlying) internal returns (uint256 used, uint256 cap) {
        vm.prank(address(meta));
        IBaseAYCAdapter(venue).sweep(address(meta));
        used = vm.lastFrameGas().gasTotalUsed;
        cap = Deploy.resolveWriteGas(vm.readFile("config.toml"), Addresses.BASE, underlying);
        console.log("sweep gas used / launch write cap / margin:", used, cap, cap - used);
    }

    /// @dev A delisting's floor protects the sweep only while the venue's write cap covers its whole sweep. At the
    /// pinned block the Morpho Prime sweep of an excess of 5,000 USDC uses less than its launch write cap
    function test_sweep_theMorphoPrimeSweepFitsItsLaunchWriteCap() public {
        ERC4626Adapter adapter = _strandPrime();
        (uint256 used, uint256 cap) = _sweepUse(address(adapter), Addresses.MORPHO_PRIME_USDC);
        assertLt(used, cap, "the Prime sweep fits its launch write cap");
    }

    /// @dev The same for the sUSDS sweep through PSM3
    function test_sweep_theSusdsSweepFitsItsLaunchWriteCap() public {
        SusdsAdapter adapter = _strandSusds();
        (uint256 used, uint256 cap) = _sweepUse(address(adapter), Addresses.SUSDS);
        assertLt(used, cap, "the sUSDS sweep fits its launch write cap");
    }
}
