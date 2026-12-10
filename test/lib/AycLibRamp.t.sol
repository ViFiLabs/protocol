// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {TEST_GAIN_RATE_BPS, TEST_READ_GAS, TEST_WRITE_GAS} from "test/utils/AycCaps.sol";
import {Test} from "@forge-std/Test.sol";
import {Vm} from "@forge-std/Vm.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";
import {AYC_KEEP_EXPOSURE_CAP, AYC_KEEP_GAS_CAP, IAYCRegistry} from "src/interfaces/core/IAYCRegistry.sol";
import {AycLibHarness} from "test/utils/AycLibHarness.sol";
import {AdapterAssetMock} from "test/utils/BaseAYCAdapterHarness.sol";
import {FaultyAYCAdapter} from "test/utils/FaultyAYCAdapter.sol";

/// @notice The exposure-cap ramp, the listing bound with its one-shot exemption, and the rule that
/// a zero-cap venue books losses and no gain.
/// @dev AUM is idle USDC plus every venue's priced value. It stays 1,000,000 USDC until a test moves
/// it, so the bounds below are exact.
contract AycLibRampTest is Test {
    uint256 internal constant AUM = 1_000_000e6;
    uint256 internal constant INITIAL = 50_000e6; // 5% of AUM
    uint256 internal constant STEP = 50_000e6; // 5% of AUM
    uint256 internal constant CEILING = 400_000e6; // 40% of AUM
    uint256 internal constant WINDOW = 7 days;
    uint256 internal constant DEPLOYED = 40_000e6;
    uint256 internal constant DONATION = 8_000e6; // 20% of DEPLOYED, the gain ceiling

    AdapterAssetMock internal asset;
    AycLibHarness internal metaVifi;
    FaultyAYCAdapter internal first;
    FaultyAYCAdapter internal venue;

    function setUp() public {
        asset = new AdapterAssetMock();
        (metaVifi, first) = _freshCore();
        venue = new FaultyAYCAdapter(address(metaVifi), address(asset));
        // The first listing in the core's life spends the exemption.
        _list(metaVifi, first, type(uint256).max);
    }

    function _ramp() internal pure returns (DataTypes.RampParams memory) {
        return DataTypes.RampParams({initialBps: 500, stepBps: 500, ceilingBps: 4_000, window: WINDOW});
    }

    function _freshCore() internal returns (AycLibHarness fresh, FaultyAYCAdapter adapter) {
        fresh = new AycLibHarness(IERC20(address(asset)), _ramp());
        adapter = new FaultyAYCAdapter(address(fresh), address(asset));
        asset.mint(address(fresh), AUM);
    }

    function _list(AycLibHarness target, FaultyAYCAdapter adapter, uint256 cap) internal {
        target.listAdapter(
            address(adapter),
            DataTypes.AdmissionParams(cap, 2_000, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS)
        );
    }

    function _cap(FaultyAYCAdapter adapter) internal view returns (uint256) {
        return metaVifi.admissionParams(address(adapter)).exposureCap;
    }

    /// @dev Lists `venue` at the initial bound and deploys into it, so it holds value and a watermark.
    function _deployed() internal {
        _list(metaVifi, venue, INITIAL);
        metaVifi.deployIdle(address(venue), DEPLOYED);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    The listing bound                       */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_listAdapter_firstListingSkipsTheInitialBound() public view {
        assertEq(_cap(first), type(uint256).max);
    }

    function test_listAdapter_refusesACapAboveTheInitialBound() public {
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__CapAboveInitial.selector, venue, INITIAL + 1, INITIAL));
        _list(metaVifi, venue, INITIAL + 1);

        _list(metaVifi, venue, INITIAL);
        assertEq(_cap(venue), INITIAL);
        assertEq(metaVifi.capRaisedAt(address(venue)), vm.getBlockTimestamp(), "a listing starts the raise clock");
    }

    function test_listAdapter_zeroCapListingSpendsTheExemption() public {
        (AycLibHarness fresh, FaultyAYCAdapter a) = _freshCore();
        FaultyAYCAdapter b = new FaultyAYCAdapter(address(fresh), address(asset));
        _list(fresh, a, 0);

        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__CapAboveInitial.selector, b, INITIAL + 1, INITIAL));
        _list(fresh, b, INITIAL + 1);
    }

    function test_listAdapter_relistingDoesNotRestoreTheExemption() public {
        metaVifi.delistAdapter(address(first));

        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__CapAboveInitial.selector, first, INITIAL + 1, INITIAL));
        _list(metaVifi, first, INITIAL + 1);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                       Raising a cap                        */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_stepAdapterCap_refusesAnUnlistedVenue() public {
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__NotListed.selector, venue));
        metaVifi.stepAdapterCap(address(venue), 1, AYC_KEEP_GAS_CAP, AYC_KEEP_GAS_CAP);
    }

    function test_stepAdapterCap_raiseWaitsAFullWindow() public {
        uint256 listedAt = vm.getBlockTimestamp();
        _list(metaVifi, venue, 0);

        vm.warp(listedAt + WINDOW - 1);
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__CapStepTooSoon.selector, venue, listedAt + WINDOW));
        metaVifi.stepAdapterCap(address(venue), STEP, AYC_KEEP_GAS_CAP, AYC_KEEP_GAS_CAP);

        vm.warp(listedAt + WINDOW);
        metaVifi.stepAdapterCap(address(venue), STEP, AYC_KEEP_GAS_CAP, AYC_KEEP_GAS_CAP);
        assertEq(_cap(venue), STEP);
        assertEq(metaVifi.capRaisedAt(address(venue)), listedAt + WINDOW, "a raise restarts the clock");
    }

    function test_stepAdapterCap_raiseIsBoundedByTheStep() public {
        _list(metaVifi, venue, 0);
        vm.warp(vm.getBlockTimestamp() + WINDOW);

        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__CapStepTooLarge.selector, venue, STEP + 1, STEP));
        metaVifi.stepAdapterCap(address(venue), STEP + 1, AYC_KEEP_GAS_CAP, AYC_KEEP_GAS_CAP);

        metaVifi.stepAdapterCap(address(venue), STEP, AYC_KEEP_GAS_CAP, AYC_KEEP_GAS_CAP);
        assertEq(_cap(venue), STEP);
    }

    /// @dev Seven full steps take a venue from the initial bound to the ceiling, and no further.
    function test_stepAdapterCap_raiseIsBoundedByTheCeiling() public {
        _list(metaVifi, venue, INITIAL);
        for (uint256 i = 0; i < 7; i++) {
            vm.warp(vm.getBlockTimestamp() + WINDOW);
            metaVifi.stepAdapterCap(address(venue), _cap(venue) + STEP, AYC_KEEP_GAS_CAP, AYC_KEEP_GAS_CAP);
        }
        assertEq(_cap(venue), CEILING);

        vm.warp(vm.getBlockTimestamp() + WINDOW);
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__CapAboveCeiling.selector, venue, CEILING + 1, CEILING));
        metaVifi.stepAdapterCap(address(venue), CEILING + 1, AYC_KEEP_GAS_CAP, AYC_KEEP_GAS_CAP);
    }

    /// @dev A cap typed at 18 decimals is about 1e12 times AUM, so the ceiling refuses it rather than
    /// letting it unbound the venue.
    function test_stepAdapterCap_refusesACapAt18Decimals() public {
        _list(metaVifi, venue, 0);
        vm.warp(vm.getBlockTimestamp() + WINDOW);

        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__CapAboveCeiling.selector, venue, 50_000e18, CEILING));
        metaVifi.stepAdapterCap(address(venue), 50_000e18, AYC_KEEP_GAS_CAP, AYC_KEEP_GAS_CAP);
    }

    function test_stepAdapterCap_boundsReadAumWhenTheStepRuns() public {
        _list(metaVifi, venue, 0);
        vm.warp(vm.getBlockTimestamp() + WINDOW);
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__CapStepTooLarge.selector, venue, 51_000e6, STEP));
        metaVifi.stepAdapterCap(address(venue), 51_000e6, AYC_KEEP_GAS_CAP, AYC_KEEP_GAS_CAP);

        // 2% more AUM moves the step bound by 5% of that.
        asset.mint(address(metaVifi), 20_000e6);
        metaVifi.stepAdapterCap(address(venue), 51_000e6, AYC_KEEP_GAS_CAP, AYC_KEEP_GAS_CAP);
        assertEq(_cap(venue), 51_000e6);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                        Cutting a cap                       */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_stepAdapterCap_cutAlwaysPassesAndKeepsTheClock() public {
        _list(metaVifi, venue, INITIAL);
        vm.warp(vm.getBlockTimestamp() + WINDOW);
        uint256 raisedAt = vm.getBlockTimestamp();
        metaVifi.stepAdapterCap(address(venue), INITIAL + STEP, AYC_KEEP_GAS_CAP, AYC_KEEP_GAS_CAP);

        metaVifi.stepAdapterCap(address(venue), 10e6, AYC_KEEP_GAS_CAP, AYC_KEEP_GAS_CAP);
        assertEq(_cap(venue), 10e6);
        assertEq(metaVifi.capRaisedAt(address(venue)), raisedAt, "a cut does not restart the clock");

        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__CapStepTooSoon.selector, venue, raisedAt + WINDOW));
        metaVifi.stepAdapterCap(address(venue), 20e6, AYC_KEEP_GAS_CAP, AYC_KEEP_GAS_CAP);
    }

    /// @dev The cap bounds the next deployment only. A position above it is the normal mature state,
    /// so a cut below the live value moves no asset and no ledger.
    function test_stepAdapterCap_cutBelowTheLiveValueMovesNothing() public {
        _deployed();
        uint256 marked = metaVifi.aycMarked(address(venue));
        uint256 principal = venue.principal();
        uint256 held = asset.balanceOf(address(venue));
        uint256 idle = asset.balanceOf(address(metaVifi));

        vm.expectEmit(true, false, false, true, address(metaVifi));
        emit IAYCRegistry.AdapterCapStepped(address(venue), 10e6);
        metaVifi.stepAdapterCap(address(venue), 10e6, AYC_KEEP_GAS_CAP, AYC_KEEP_GAS_CAP);

        assertEq(metaVifi.aycMarked(address(venue)), marked, "aycMarked");
        assertEq(venue.principal(), principal, "principal");
        assertEq(asset.balanceOf(address(venue)), held, "venue assets");
        assertEq(asset.balanceOf(address(metaVifi)), idle, "idle");
        assertEq(metaVifi.aycValue(), DEPLOYED, "value");
    }

    function test_stepAdapterCap_cutToZeroBlocksDeploysAndKeepsTheVenueListed() public {
        _deployed();
        metaVifi.stepAdapterCap(address(venue), 0, AYC_KEEP_GAS_CAP, AYC_KEEP_GAS_CAP);

        vm.expectRevert(
            abi.encodeWithSelector(Errors.AYC__ExposureCapExceeded.selector, venue, venue.principal(), 1, 0)
        );
        metaVifi.deployIdle(address(venue), 1);
        assertEq(metaVifi.adapterCount(), 2);
        assertEq(metaVifi.adapters(1), address(venue));
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    A zero-cap venue                        */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The Summer.fi path: shares sent into a de-admitted venue must not lift the price. The
    /// same donation into an open venue does count, up to the gain ceiling, which is what the zero
    /// cap turns off.
    function test_readState_zeroCapVenueBooksNoGainFromADonation() public {
        _deployed();
        asset.mint(address(venue), DONATION);
        assertEq(metaVifi.aycValue(), DEPLOYED + DONATION, "an open venue counts the donation");

        metaVifi.stepAdapterCap(address(venue), 0, AYC_KEEP_GAS_CAP, AYC_KEEP_GAS_CAP);
        assertEq(metaVifi.aycValue(), DEPLOYED, "a zero-cap venue counts its watermark");
        (, uint256[] memory values, bool[] memory readable) = metaVifi.snapshot();
        assertEq(values[1], DEPLOYED, "the mark reads the watermark");
        assertTrue(readable[1], "the venue is still trusted, so its losses still mark");
    }

    function test_readState_zeroCapVenueStillShowsALoss() public {
        _deployed();
        metaVifi.stepAdapterCap(address(venue), 0, AYC_KEEP_GAS_CAP, AYC_KEEP_GAS_CAP);
        venue.lose(10_000e6);
        assertEq(metaVifi.aycValue(), DEPLOYED - 10_000e6);
    }

    /// @dev Reopening would book every gain the venue reported while closed, which is what a
    /// donation made before a scheduled raise waits for. So a step to zero is final.
    function test_stepAdapterCap_stepToZeroIsFinal() public {
        _deployed();
        metaVifi.stepAdapterCap(address(venue), 0, AYC_KEEP_GAS_CAP, AYC_KEEP_GAS_CAP);
        asset.mint(address(venue), DONATION);
        vm.warp(vm.getBlockTimestamp() + WINDOW);

        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__VenueClosed.selector, venue));
        metaVifi.stepAdapterCap(address(venue), 1, AYC_KEEP_GAS_CAP, AYC_KEEP_GAS_CAP);
        metaVifi.stepAdapterCap(address(venue), 0, AYC_KEEP_GAS_CAP, AYC_KEEP_GAS_CAP);
        assertEq(metaVifi.aycValue(), DEPLOYED, "the donation is never booked");
    }

    /// @dev A venue listed at zero is open: a zero step on it closes nothing, so it can still ramp.
    function test_stepAdapterCap_zeroStepOnAVenueListedAtZeroDoesNotClose() public {
        _list(metaVifi, venue, 0);
        metaVifi.stepAdapterCap(address(venue), 0, AYC_KEEP_GAS_CAP, AYC_KEEP_GAS_CAP);
        vm.warp(vm.getBlockTimestamp() + WINDOW);
        metaVifi.stepAdapterCap(address(venue), STEP, AYC_KEEP_GAS_CAP, AYC_KEEP_GAS_CAP);
        assertEq(_cap(venue), STEP);
    }

    /// @dev A closed venue returns only as a fresh listing, after it has emptied.
    function test_listAdapter_relistingAClosedVenueOpensItAgain() public {
        _deployed();
        metaVifi.stepAdapterCap(address(venue), 0, AYC_KEEP_GAS_CAP, AYC_KEEP_GAS_CAP);
        metaVifi.fund(asset.balanceOf(address(metaVifi)) + DEPLOYED);
        metaVifi.delistAdapter(address(venue));

        _list(metaVifi, venue, 0);
        vm.warp(vm.getBlockTimestamp() + WINDOW);
        metaVifi.stepAdapterCap(address(venue), STEP, AYC_KEEP_GAS_CAP, AYC_KEEP_GAS_CAP);
        assertEq(_cap(venue), STEP);
    }

    /// @dev `fund` reads the venue raw, so it pays out every dollar the venue holds, including a
    /// gain the books never took. Once empty, the venue can leave the set.
    function test_fund_paysOutAZeroCapVenueInFull() public {
        _deployed();
        metaVifi.stepAdapterCap(address(venue), 0, AYC_KEEP_GAS_CAP, AYC_KEEP_GAS_CAP);
        asset.mint(address(venue), DONATION);
        uint256 idle = asset.balanceOf(address(metaVifi));

        metaVifi.fund(idle + DEPLOYED + DONATION);

        assertEq(asset.balanceOf(address(metaVifi)), idle + DEPLOYED + DONATION, "idle");
        assertEq(asset.balanceOf(address(venue)), 0, "venue");
        assertEq(metaVifi.aycMarked(address(venue)), 0, "watermark");
        metaVifi.delistAdapter(address(venue));
        assertEq(metaVifi.adapterCount(), 1);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      The ramp invariant                    */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Any sequence of steps and waits: a step succeeds exactly when the model allows it. A cut
    /// always passes. A raise needs an open venue, a full window, at most one step, and at most the
    /// ceiling; a step to zero from a nonzero cap closes the venue.
    function test_fuzz_stepAdapterCap_noSequenceOutrunsTheRamp(uint256[12] calldata caps, uint256[12] calldata gaps)
        public
    {
        _list(metaVifi, venue, 0);
        uint256 cap;
        uint256 raisedAt = vm.getBlockTimestamp();
        bool closed;
        for (uint256 i = 0; i < caps.length; i++) {
            vm.warp(vm.getBlockTimestamp() + bound(gaps[i], 0, 2 * WINDOW));
            uint256 newCap = bound(caps[i], 0, cap + 2 * STEP);
            bool allowed = newCap <= cap
                || (!closed && vm.getBlockTimestamp() >= raisedAt + WINDOW && newCap <= CEILING && newCap - cap <= STEP);

            try metaVifi.stepAdapterCap(address(venue), newCap, AYC_KEEP_GAS_CAP, AYC_KEEP_GAS_CAP) {
                assertTrue(allowed, "a step the ramp forbids passed");
                if (newCap > cap) raisedAt = vm.getBlockTimestamp();
                if (newCap == 0 && cap != 0) closed = true;
                cap = newCap;
            } catch {
                assertFalse(allowed, "a step the ramp allows failed");
            }
            assertLe(_cap(venue), CEILING, "the cap passed the ceiling");
            assertEq(_cap(venue), cap);
        }
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*             The gas caps on the same step                  */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    uint256 internal constant RAISED_READ = 450_000;
    uint256 internal constant RAISED_WRITE = 900_000;

    function _gasOnly(FaultyAYCAdapter adapter, uint256 readGas, uint256 writeGas) internal {
        metaVifi.stepAdapterCap(address(adapter), AYC_KEEP_EXPOSURE_CAP, readGas, writeGas);
    }

    /// @dev A gas raise inside the ramp window passes, leaves the raise clock and the exposure cap as they are, and
    /// emits only the gas event, while an exposure raise at the same moment is too soon
    function test_stepAdapterCap_aGasRaiseInsideTheWindowLeavesTheRampAlone() public {
        _deployed();
        uint256 raisedAt = metaVifi.capRaisedAt(address(venue));
        vm.warp(raisedAt + 1 days);
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__CapStepTooSoon.selector, venue, raisedAt + WINDOW));
        metaVifi.stepAdapterCap(address(venue), INITIAL + STEP, AYC_KEEP_GAS_CAP, AYC_KEEP_GAS_CAP);

        vm.recordLogs();
        _gasOnly(venue, RAISED_READ, RAISED_WRITE);
        Vm.Log[] memory logs = vm.getRecordedLogs();
        assertEq(logs.length, 1, "one event");
        assertEq(logs[0].topics[0], IAYCRegistry.AdapterGasCapsRaised.selector, "the gas event");
        assertEq(metaVifi.capRaisedAt(address(venue)), raisedAt, "the raise clock is untouched");
        assertEq(_cap(venue), INITIAL, "the exposure cap is untouched");
        assertEq(metaVifi.admissionParams(address(venue)).readGas, RAISED_READ);
        assertEq(metaVifi.admissionParams(address(venue)).writeGas, RAISED_WRITE);
    }

    /// @dev A venue closed by a step to zero still takes a gas raise, and stays closed
    function test_stepAdapterCap_aGasRaiseWorksOnAClosedVenue() public {
        _deployed();
        metaVifi.stepAdapterCap(address(venue), 0, AYC_KEEP_GAS_CAP, AYC_KEEP_GAS_CAP);
        _gasOnly(venue, RAISED_READ, AYC_KEEP_GAS_CAP);
        assertEq(metaVifi.admissionParams(address(venue)).readGas, RAISED_READ);
        assertEq(_cap(venue), 0);
        vm.warp(vm.getBlockTimestamp() + WINDOW);
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__VenueClosed.selector, venue));
        metaVifi.stepAdapterCap(address(venue), 1, AYC_KEEP_GAS_CAP, AYC_KEEP_GAS_CAP);
    }

    /// @dev A venue listed at zero takes a gas raise with no wait, and its cap stays zero
    function test_stepAdapterCap_aGasRaiseWorksOnAZeroCapVenue() public {
        _list(metaVifi, venue, 0);
        _gasOnly(venue, AYC_KEEP_GAS_CAP, RAISED_WRITE);
        assertEq(metaVifi.admissionParams(address(venue)).writeGas, RAISED_WRITE);
        assertEq(metaVifi.admissionParams(address(venue)).readGas, TEST_READ_GAS, "the other cap is kept");
        assertEq(_cap(venue), 0);
    }

    /// @dev The keep value leaves the exposure cap of a venue listed with the largest cap as well
    function test_stepAdapterCap_theKeepValueLeavesTheLargestCap() public {
        _gasOnly(first, RAISED_READ, RAISED_WRITE);
        assertEq(_cap(first), type(uint256).max);
        assertEq(metaVifi.admissionParams(address(first)).readGas, RAISED_READ);
    }

    /// @dev A call that moves both applies both, in one step that starts the raise clock, and emits both events
    function test_stepAdapterCap_aCombinedCallMovesBoth() public {
        _deployed();
        vm.warp(vm.getBlockTimestamp() + WINDOW);
        vm.recordLogs();
        metaVifi.stepAdapterCap(address(venue), INITIAL + STEP, RAISED_READ, RAISED_WRITE);
        Vm.Log[] memory logs = vm.getRecordedLogs();
        assertEq(logs.length, 2, "both events");
        assertEq(logs[0].topics[0], IAYCRegistry.AdapterCapStepped.selector);
        assertEq(logs[1].topics[0], IAYCRegistry.AdapterGasCapsRaised.selector);
        assertEq(_cap(venue), INITIAL + STEP);
        assertEq(metaVifi.capRaisedAt(address(venue)), vm.getBlockTimestamp());
        assertEq(metaVifi.admissionParams(address(venue)).readGas, RAISED_READ);
        assertEq(metaVifi.admissionParams(address(venue)).writeGas, RAISED_WRITE);
    }

    /// @dev A combined call whose exposure part the ramp refuses moves nothing, the gas caps included
    function test_stepAdapterCap_aCombinedCallIsAtomic() public {
        _deployed();
        uint256 raisedAt = metaVifi.capRaisedAt(address(venue));
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__CapStepTooSoon.selector, venue, raisedAt + WINDOW));
        metaVifi.stepAdapterCap(address(venue), INITIAL + STEP, RAISED_READ, RAISED_WRITE);
        assertEq(metaVifi.admissionParams(address(venue)).readGas, TEST_READ_GAS);
        assertEq(metaVifi.admissionParams(address(venue)).writeGas, TEST_WRITE_GAS);
    }

    /// @dev A cut carries a gas raise, and emits both events
    function test_stepAdapterCap_aCutCarriesAGasRaise() public {
        _deployed();
        vm.recordLogs();
        metaVifi.stepAdapterCap(address(venue), 10e6, RAISED_READ, AYC_KEEP_GAS_CAP);
        assertEq(vm.getRecordedLogs().length, 2);
        assertEq(_cap(venue), 10e6);
        assertEq(metaVifi.admissionParams(address(venue)).readGas, RAISED_READ);
    }

    /// @dev A call that changes nothing reverts: both gas args left, or both equal to the caps, with the exposure kept
    function test_stepAdapterCap_aCallThatChangesNothingReverts() public {
        _deployed();
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__NothingToStep.selector, venue));
        _gasOnly(venue, AYC_KEEP_GAS_CAP, AYC_KEEP_GAS_CAP);
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__NothingToStep.selector, venue));
        _gasOnly(venue, TEST_READ_GAS, TEST_WRITE_GAS);
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__NothingToStep.selector, venue));
        _gasOnly(venue, TEST_READ_GAS, AYC_KEEP_GAS_CAP);
    }

    /// @dev One gas cap may stay as it is while the other rises, by the keep value or by an equal value
    function test_stepAdapterCap_oneGasCapMayStayWhileTheOtherRises() public {
        _deployed();
        _gasOnly(venue, RAISED_READ, AYC_KEEP_GAS_CAP);
        assertEq(metaVifi.admissionParams(address(venue)).writeGas, TEST_WRITE_GAS);
        _gasOnly(venue, RAISED_READ, RAISED_WRITE);
        assertEq(metaVifi.admissionParams(address(venue)).readGas, RAISED_READ);
        assertEq(metaVifi.admissionParams(address(venue)).writeGas, RAISED_WRITE);
    }

    /// @dev A lower gas cap reverts even when the exposure part is a cut
    function test_stepAdapterCap_aLowerGasCapRevertsWithACut() public {
        _deployed();
        _gasOnly(venue, RAISED_READ, RAISED_WRITE);
        vm.expectRevert(
            abi.encodeWithSelector(
                Errors.AYC__GasCapLowered.selector, venue, RAISED_READ, RAISED_WRITE, RAISED_READ - 1, RAISED_WRITE
            )
        );
        metaVifi.stepAdapterCap(address(venue), 0, RAISED_READ - 1, AYC_KEEP_GAS_CAP);
    }
}
