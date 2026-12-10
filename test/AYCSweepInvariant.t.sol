// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {TEST_GAIN_RATE_BPS, TEST_READ_GAS, TEST_WRITE_GAS} from "test/utils/AycCaps.sol";
import {Test} from "@forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {AycLibHarness} from "test/utils/AycLibHarness.sol";
import {AdapterAssetMock} from "test/utils/BaseAYCAdapterHarness.sol";
import {FaultyAYCAdapter} from "test/utils/FaultyAYCAdapter.sol";

/// @notice Drives the registry with two cash venues. Deposits, donations, pulls of any size, delistings and
/// relistings run in any order. Every call is guarded or caught, so a handler call never reverts.
contract AYCSweepHandler is Test {
    uint256 internal constant CAP = 100e6;
    uint256 internal constant MAX_DONATION = 1_000e6;
    uint256 internal constant MAX_PULL_ABOVE_IDLE = 400e6;

    AdapterAssetMock internal asset;
    AycLibHarness internal metaVifi;
    FaultyAYCAdapter[2] internal venues;

    uint256 public minted;
    uint256 public delistings;
    uint256 public sweptTotal;

    constructor(AdapterAssetMock _asset, AycLibHarness _metaVifi, FaultyAYCAdapter[2] memory _venues, uint256 _minted) {
        asset = _asset;
        metaVifi = _metaVifi;
        venues = _venues;
        minted = _minted;
    }

    function isListed(address venue) public view returns (bool) {
        return metaVifi.admissionParams(venue).maxAge != 0;
    }

    function venueAt(uint256 index) external view returns (address) {
        return address(venues[index]);
    }

    function deploy(uint256 venueSeed, uint256 amountSeed) external {
        address venue = address(venues[venueSeed % 2]);
        uint256 idle = asset.balanceOf(address(metaVifi));
        if (!isListed(venue) || idle == 0) return;
        uint256 amount = bound(amountSeed, 1, idle > CAP ? CAP : idle);
        try metaVifi.deployIdle(venue, amount) {} catch {}
    }

    /// @dev Only a listed venue is donated to: a transfer to a venue after its delisting is out of reach
    function donate(uint256 venueSeed, uint256 amountSeed) external {
        address venue = address(venues[venueSeed % 2]);
        if (!isListed(venue)) return;
        uint256 amount = bound(amountSeed, 1, MAX_DONATION);
        asset.mint(venue, amount);
        minted += amount;
    }

    /// @dev A pull of any size, so some pulls take a venue's whole counted value at its ceiling
    function pull(uint256 amountSeed) external {
        uint256 target = asset.balanceOf(address(metaVifi)) + bound(amountSeed, 1, MAX_PULL_ABOVE_IDLE);
        try metaVifi.fund(target) {} catch {}
    }

    function delist(uint256 venueSeed) external {
        address venue = address(venues[venueSeed % 2]);
        if (!isListed(venue)) return;
        uint256 before = asset.balanceOf(address(metaVifi));
        try metaVifi.delistAdapter(venue) {
            delistings++;
            sweptTotal += asset.balanceOf(address(metaVifi)) - before;
        } catch {}
    }

    function relist(uint256 venueSeed) external {
        address venue = address(venues[venueSeed % 2]);
        if (isListed(venue)) return;
        try metaVifi.listAdapter(
            venue,
            DataTypes.AdmissionParams(CAP, 2_000, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS)
        ) {}
            catch {}
    }
}

/// @notice A stateful campaign over the delisting of venues that were pulled empty at their gain ceiling or
/// received a transfer after they were emptied. A delisted venue holds nothing and keeps no basis or
/// watermark, and no USDC is lost or created.
/// forge-config: pr.invariant.runs = 300
/// forge-config: pr.invariant.depth = 100
/// forge-config: ci.invariant.runs = 300
/// forge-config: ci.invariant.depth = 100
contract AYCSweepInvariantTest is Test {
    uint256 internal constant CORE_SEED = 200e6;

    AdapterAssetMock internal asset;
    AycLibHarness internal metaVifi;
    AYCSweepHandler internal handler;
    FaultyAYCAdapter[2] internal venues;

    function setUp() public {
        asset = new AdapterAssetMock();
        // An open ramp: this campaign is about delisting, not the cap ramp
        metaVifi = new AycLibHarness(IERC20(address(asset)), DataTypes.RampParams(10_000, 10_000, 10_000, 0));
        asset.mint(address(metaVifi), CORE_SEED);
        for (uint256 i = 0; i < venues.length; i++) {
            venues[i] = new FaultyAYCAdapter(address(metaVifi), address(asset));
            metaVifi.listAdapter(
                address(venues[i]),
                DataTypes.AdmissionParams(
                    100e6, 2_000, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS
                )
            );
        }
        handler = new AYCSweepHandler(asset, metaVifi, venues, CORE_SEED);
        targetContract(address(handler));
    }

    /// @dev Drives every path of the handler once, in an order that sweeps value above the ceiling
    function test_handler_sweepsTheValueAboveTheCeilingAndTheLateTransfer() public {
        handler.deploy(0, 100e6);
        handler.deploy(1, 100e6);
        handler.donate(0, 49e6);
        // Each venue's pull is capped at its ceiling, so a pull above both takes venue 0 whole and the idle
        // plus venue 1 pays the rest
        handler.pull(150e6);
        assertEq(venues[0].principal(), 0, "the first venue was pulled whole at its ceiling");
        assertGt(asset.balanceOf(address(venues[0])), 0, "and value above the ceiling stays in it");
        uint256 left = asset.balanceOf(address(venues[0]));

        handler.delist(0);

        assertEq(handler.delistings(), 1);
        assertEq(handler.sweptTotal(), left, "the sweep returned the excess");
        assertEq(asset.balanceOf(address(venues[0])), 0);
        assertFalse(handler.isListed(address(venues[0])));

        handler.relist(0);
        assertTrue(handler.isListed(address(venues[0])));
        assertEq(metaVifi.aycMarked(address(venues[0])), 0);
        assertEq(venues[0].valuationInUSDC(), 0, "the relisted venue starts with no allowance");
        _checkConservation();
        _checkDelistedVenuesHoldNothing();
    }

    function _checkConservation() internal view {
        uint256 total = asset.balanceOf(address(metaVifi));
        for (uint256 i = 0; i < venues.length; i++) {
            total += asset.balanceOf(address(venues[i]));
        }
        assertEq(total, handler.minted(), "USDC was lost or created");
    }

    function _checkDelistedVenuesHoldNothing() internal view {
        for (uint256 i = 0; i < venues.length; i++) {
            address venue = handler.venueAt(i);
            if (handler.isListed(venue)) continue;
            assertEq(asset.balanceOf(venue), 0, "a delisted venue holds USDC");
            assertEq(venues[i].principal(), 0, "a delisted venue keeps a basis");
            assertEq(metaVifi.aycMarked(venue), 0, "a delisted venue keeps a watermark");
        }
    }

    function invariant_noUsdcIsLostOrCreated() public view {
        _checkConservation();
    }

    function invariant_aDelistedVenueHoldsNothingAndKeepsNoBasisOrWatermark() public view {
        _checkDelistedVenuesHoldNothing();
    }

    function invariant_theCoreOnlyGainsFromSweeps() public view {
        assertLe(handler.sweptTotal(), handler.minted(), "more swept than ever existed");
    }
}
