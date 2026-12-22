// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {TEST_GAIN_RATE_BPS, TEST_READ_GAS, TEST_WRITE_GAS} from "test/utils/AycCaps.sol";
import {Test} from "@forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";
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
    /// @dev Calls that landed and calls refused by name, per action
    mapping(bytes4 => uint256) public landed;
    mapping(bytes4 => uint256) public refused;
    /// @dev Calls that reverted with an error the design does not name for them, the first of them
    uint256 public unclassifiedReverts;
    bytes4 public firstUnclassifiedAction;
    bytes public firstUnclassifiedReason;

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
        try metaVifi.deployIdle(venue, amount) {
            landed[this.deploy.selector]++;
        } catch (bytes memory reason) {
            _refusal(this.deploy.selector, reason);
        }
    }

    /// @dev Only a listed venue is donated to: a transfer to a venue after its delisting is out of reach
    function donate(uint256 venueSeed, uint256 amountSeed) external {
        address venue = address(venues[venueSeed % 2]);
        if (!isListed(venue)) return;
        uint256 amount = bound(amountSeed, 1, MAX_DONATION);
        asset.mint(venue, amount);
        minted += amount;
        landed[this.donate.selector]++;
    }

    /// @dev A pull of any size, so some pulls take a venue's whole counted value at its ceiling
    function pull(uint256 amountSeed) external {
        uint256 target = asset.balanceOf(address(metaVifi)) + bound(amountSeed, 1, MAX_PULL_ABOVE_IDLE);
        try metaVifi.fund(target) {
            landed[this.pull.selector]++;
        } catch (bytes memory reason) {
            _refusal(this.pull.selector, reason);
        }
    }

    function delist(uint256 venueSeed) external {
        address venue = address(venues[venueSeed % 2]);
        if (!isListed(venue)) return;
        uint256 before = asset.balanceOf(address(metaVifi));
        try metaVifi.delistAdapter(venue) {
            landed[this.delist.selector]++;
            delistings++;
            sweptTotal += asset.balanceOf(address(metaVifi)) - before;
        } catch (bytes memory reason) {
            _refusal(this.delist.selector, reason);
        }
    }

    function relist(uint256 venueSeed) external {
        address venue = address(venues[venueSeed % 2]);
        if (isListed(venue)) return;
        try metaVifi.listAdapter(
            venue,
            DataTypes.AdmissionParams(CAP, 2_000, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS)
        ) {
            landed[this.relist.selector]++;
        } catch (bytes memory reason) {
            _refusal(this.relist.selector, reason);
        }
    }

    /// @dev The refusals the design makes by name, for each action that has any. A venue is delisted only once it
    /// holds no basis, no watermark and no value the registry counts, a pull of more than the venues can pay is
    /// refused, and a deposit stays under the venue's cap
    function _isDesigned(bytes4 action, bytes4 s) internal view returns (bool) {
        if (action == this.delist.selector) return s == Errors.AYC__VenueNotEmpty.selector;
        if (action == this.pull.selector) return s == Errors.Core__VenueCannotPay.selector;
        if (action == this.deploy.selector) return s == Errors.AYC__ExposureCapExceeded.selector;
        return false;
    }

    function _refusal(bytes4 action, bytes memory reason) internal {
        bytes4 s = reason.length >= 4 ? bytes4(reason) : bytes4(0);
        if (_isDesigned(action, s)) {
            refused[action]++;
            return;
        }
        if (unclassifiedReverts == 0) {
            firstUnclassifiedAction = action;
            firstUnclassifiedReason = reason;
        }
        unclassifiedReverts++;
    }
}

/// @notice A stateful campaign over the delisting of venues that were pulled empty at their gain ceiling or
/// received a transfer after they were emptied. A delisted venue holds nothing and keeps no basis or
/// watermark, and no USDC is lost or created.
/// forge-config: pr.invariant.runs = 300
/// forge-config: pr.invariant.depth = 100
/// forge-config: ci.invariant.runs = 300
/// forge-config: ci.invariant.depth = 100
/// forge-config: nightly.invariant.runs = 300
/// forge-config: nightly.invariant.depth = 100
contract AYCSweepInvariantTest is Test {
    uint256 internal constant CORE_SEED = 200e6;
    uint256 internal constant BPS = 10_000;
    /// @dev The gain ceiling the venues are listed with, in bps of their basis
    uint256 internal constant MAX_GAIN_BPS = 2_000;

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
                    100e6, MAX_GAIN_BPS, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS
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
        _checkCountedValue();

        bytes4[5] memory actions = [
            AYCSweepHandler.deploy.selector,
            AYCSweepHandler.donate.selector,
            AYCSweepHandler.pull.selector,
            AYCSweepHandler.delist.selector,
            AYCSweepHandler.relist.selector
        ];
        for (uint256 i = 0; i < actions.length; i++) {
            assertGt(handler.landed(actions[i]), 0, "an action never landed in the opening script");
        }
        assertEq(handler.unclassifiedReverts(), 0, "an opening action reverted");
    }

    /// @dev Logs what the last run landed and was refused by name, so a campaign that silently stopped reaching an
    /// action is visible in `-vv` output
    function afterInvariant() public {
        emit log_named_uint("landed deploy", handler.landed(AYCSweepHandler.deploy.selector));
        emit log_named_uint("landed donate", handler.landed(AYCSweepHandler.donate.selector));
        emit log_named_uint("landed pull", handler.landed(AYCSweepHandler.pull.selector));
        emit log_named_uint("landed delist", handler.landed(AYCSweepHandler.delist.selector));
        emit log_named_uint("landed relist", handler.landed(AYCSweepHandler.relist.selector));
        emit log_named_uint("refused deploy", handler.refused(AYCSweepHandler.deploy.selector));
        emit log_named_uint("refused pull", handler.refused(AYCSweepHandler.pull.selector));
        emit log_named_uint("refused delist", handler.refused(AYCSweepHandler.delist.selector));
        emit log_named_uint("refused relist", handler.refused(AYCSweepHandler.relist.selector));
    }

    /// @dev The value the registry counts for the listed venues is USDC they hold, and never more than their basis
    /// plus the gain ceiling lets through: a donation above the ceiling stays uncounted
    function _checkCountedValue() internal view {
        (uint256 total,) = metaVifi.aycStatus();
        uint256 held;
        uint256 ceiling;
        for (uint256 i = 0; i < venues.length; i++) {
            if (!handler.isListed(address(venues[i]))) continue;
            held += asset.balanceOf(address(venues[i]));
            ceiling += venues[i].principal() * (BPS + MAX_GAIN_BPS) / BPS;
        }
        assertLe(total, held, "the registry counts USDC no venue holds");
        assertLe(total, ceiling, "the registry counts value past the gain ceiling");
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

    function invariant_theRegistryCountsOnlyBackedValueUnderTheCeiling() public view {
        _checkCountedValue();
    }

    function invariant_noUnclassifiedRevert() public view {
        assertEq(
            handler.unclassifiedReverts(),
            0,
            string.concat(
                "a handler call reverted with an unnamed error: ",
                vm.toString(handler.firstUnclassifiedAction()),
                " ",
                vm.toString(handler.firstUnclassifiedReason())
            )
        );
    }

    function invariant_theCoreOnlyGainsFromSweeps() public view {
        assertLe(handler.sweptTotal(), handler.minted(), "more swept than ever existed");
    }
}
