// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";
import {IMetaVifi} from "src/interfaces/IMetaVifi.sol";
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
    AycLibHarness internal core;
    FaultyAYCAdapter internal first;
    FaultyAYCAdapter internal venue;

    function setUp() public {
        asset = new AdapterAssetMock();
        (core, first) = _freshCore();
        venue = new FaultyAYCAdapter(address(core), address(asset));
        // The first listing in the core's life spends the exemption.
        _list(core, first, type(uint256).max);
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
        target.listAdapter(address(adapter), DataTypes.AdmissionParams(cap, 2_000, 21 days, 7 days));
    }

    function _cap(FaultyAYCAdapter adapter) internal view returns (uint256) {
        return core.admissionParams(address(adapter)).exposureCap;
    }

    /// @dev Lists `venue` at the initial bound and deploys into it, so it holds value and a watermark.
    function _deployed() internal {
        _list(core, venue, INITIAL);
        core.deployIdle(address(venue), DEPLOYED);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    The listing bound                       */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_listAdapter_firstListingSkipsTheInitialBound() public view {
        assertEq(_cap(first), type(uint256).max);
    }

    function test_listAdapter_refusesACapAboveTheInitialBound() public {
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__CapAboveInitial.selector, venue, INITIAL + 1, INITIAL));
        _list(core, venue, INITIAL + 1);

        _list(core, venue, INITIAL);
        assertEq(_cap(venue), INITIAL);
        assertEq(core.capRaisedAt(address(venue)), vm.getBlockTimestamp(), "a listing starts the raise clock");
    }

    function test_listAdapter_zeroCapListingSpendsTheExemption() public {
        (AycLibHarness fresh, FaultyAYCAdapter a) = _freshCore();
        FaultyAYCAdapter b = new FaultyAYCAdapter(address(fresh), address(asset));
        _list(fresh, a, 0);

        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__CapAboveInitial.selector, b, INITIAL + 1, INITIAL));
        _list(fresh, b, INITIAL + 1);
    }

    function test_listAdapter_relistingDoesNotRestoreTheExemption() public {
        core.delistAdapter(address(first));
        assertEq(core.capRaisedAt(address(first)), 0, "delisting clears the raise clock");

        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__CapAboveInitial.selector, first, INITIAL + 1, INITIAL));
        _list(core, first, INITIAL + 1);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                       Raising a cap                        */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_stepAdapterCap_refusesAnUnlistedVenue() public {
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__NotListed.selector, venue));
        core.stepAdapterCap(address(venue), 1);
    }

    function test_stepAdapterCap_raiseWaitsAFullWindow() public {
        uint256 listedAt = vm.getBlockTimestamp();
        _list(core, venue, 0);

        vm.warp(listedAt + WINDOW - 1);
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__CapStepTooSoon.selector, venue, listedAt + WINDOW));
        core.stepAdapterCap(address(venue), STEP);

        vm.warp(listedAt + WINDOW);
        core.stepAdapterCap(address(venue), STEP);
        assertEq(_cap(venue), STEP);
        assertEq(core.capRaisedAt(address(venue)), listedAt + WINDOW, "a raise restarts the clock");
    }

    function test_stepAdapterCap_raiseIsBoundedByTheStep() public {
        _list(core, venue, 0);
        vm.warp(vm.getBlockTimestamp() + WINDOW);

        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__CapStepTooLarge.selector, venue, STEP + 1, STEP));
        core.stepAdapterCap(address(venue), STEP + 1);

        core.stepAdapterCap(address(venue), STEP);
        assertEq(_cap(venue), STEP);
    }

    /// @dev Seven full steps take a venue from the initial bound to the ceiling, and no further.
    function test_stepAdapterCap_raiseIsBoundedByTheCeiling() public {
        _list(core, venue, INITIAL);
        for (uint256 i = 0; i < 7; i++) {
            vm.warp(vm.getBlockTimestamp() + WINDOW);
            core.stepAdapterCap(address(venue), _cap(venue) + STEP);
        }
        assertEq(_cap(venue), CEILING);

        vm.warp(vm.getBlockTimestamp() + WINDOW);
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__CapAboveCeiling.selector, venue, CEILING + 1, CEILING));
        core.stepAdapterCap(address(venue), CEILING + 1);
    }

    /// @dev A cap typed at 18 decimals is about 1e12 times AUM, so the ceiling refuses it rather than
    /// letting it unbound the venue.
    function test_stepAdapterCap_refusesACapAt18Decimals() public {
        _list(core, venue, 0);
        vm.warp(vm.getBlockTimestamp() + WINDOW);

        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__CapAboveCeiling.selector, venue, 50_000e18, CEILING));
        core.stepAdapterCap(address(venue), 50_000e18);
    }

    function test_stepAdapterCap_boundsReadAumWhenTheStepRuns() public {
        _list(core, venue, 0);
        vm.warp(vm.getBlockTimestamp() + WINDOW);
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__CapStepTooLarge.selector, venue, 51_000e6, STEP));
        core.stepAdapterCap(address(venue), 51_000e6);

        // 2% more AUM moves the step bound by 5% of that.
        asset.mint(address(core), 20_000e6);
        core.stepAdapterCap(address(venue), 51_000e6);
        assertEq(_cap(venue), 51_000e6);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                        Cutting a cap                       */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_stepAdapterCap_cutAlwaysPassesAndKeepsTheClock() public {
        _list(core, venue, INITIAL);
        vm.warp(vm.getBlockTimestamp() + WINDOW);
        uint256 raisedAt = vm.getBlockTimestamp();
        core.stepAdapterCap(address(venue), INITIAL + STEP);

        core.stepAdapterCap(address(venue), 10e6);
        assertEq(_cap(venue), 10e6);
        assertEq(core.capRaisedAt(address(venue)), raisedAt, "a cut does not restart the clock");

        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__CapStepTooSoon.selector, venue, raisedAt + WINDOW));
        core.stepAdapterCap(address(venue), 20e6);
    }

    /// @dev The cap bounds the next deployment only. A position above it is the normal mature state,
    /// so a cut below the live value moves no asset and no ledger.
    function test_stepAdapterCap_cutBelowTheLiveValueMovesNothing() public {
        _deployed();
        uint256 marked = core.aycMarked(address(venue));
        uint256 principal = venue.principal();
        uint256 held = asset.balanceOf(address(venue));
        uint256 idle = asset.balanceOf(address(core));

        vm.expectEmit(true, false, false, true, address(core));
        emit IMetaVifi.AdapterCapStepped(address(venue), 10e6);
        core.stepAdapterCap(address(venue), 10e6);

        assertEq(core.aycMarked(address(venue)), marked, "aycMarked");
        assertEq(venue.principal(), principal, "principal");
        assertEq(asset.balanceOf(address(venue)), held, "venue assets");
        assertEq(asset.balanceOf(address(core)), idle, "idle");
        assertEq(core.aycValue(), DEPLOYED, "value");
    }

    function test_stepAdapterCap_cutToZeroBlocksDeploysAndKeepsTheVenueListed() public {
        _deployed();
        core.stepAdapterCap(address(venue), 0);

        vm.expectRevert(
            abi.encodeWithSelector(Errors.AYC__ExposureCapExceeded.selector, venue, venue.principal(), 1, 0)
        );
        core.deployIdle(address(venue), 1);
        assertEq(core.adapterCount(), 2);
        assertEq(core.adapters(1), address(venue));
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
        assertEq(core.aycValue(), DEPLOYED + DONATION, "an open venue counts the donation");

        core.stepAdapterCap(address(venue), 0);
        assertEq(core.aycValue(), DEPLOYED, "a zero-cap venue counts its watermark");
        (, uint256[] memory values, bool[] memory readable) = core.snapshot();
        assertEq(values[1], DEPLOYED, "the mark reads the watermark");
        assertTrue(readable[1], "the venue is still trusted, so its losses still mark");
    }

    function test_readState_zeroCapVenueStillShowsALoss() public {
        _deployed();
        core.stepAdapterCap(address(venue), 0);
        venue.lose(10_000e6);
        assertEq(core.aycValue(), DEPLOYED - 10_000e6);
    }

    /// @dev The attack waits for a scheduled reopening: shares donated while the venue is closed would
    /// book as gain at the first mark after the raise. Reopening pays that excess out first, so it
    /// lands as idle USDC and the venue is left at or under its watermark, with nothing to book.
    function test_stepAdapterCap_reopeningPaysOutTheValueAboveTheWatermark() public {
        _deployed();
        core.stepAdapterCap(address(venue), 0);
        asset.mint(address(venue), DONATION);
        uint256 idle = asset.balanceOf(address(core));

        vm.warp(vm.getBlockTimestamp() + WINDOW);
        core.stepAdapterCap(address(venue), 10e6);

        assertEq(asset.balanceOf(address(core)), idle + DONATION, "the excess is paid into idle");
        assertEq(core.aycMarked(address(venue)), DEPLOYED, "the watermark does not move");
        // The adapter's pro rata basis rounds the value one unit under the watermark, never over it.
        assertLe(core.aycValue(), DEPLOYED, "no gain is left to book");
        assertApproxEqAbs(core.aycValue(), DEPLOYED, 1);
        assertEq(_cap(venue), 10e6);
    }

    function test_stepAdapterCap_reopeningRefusesAVenueThatCannotPay() public {
        _deployed();
        core.stepAdapterCap(address(venue), 0);
        asset.mint(address(venue), DONATION);
        venue.setCannotPay(true);

        vm.warp(vm.getBlockTimestamp() + WINDOW);
        vm.expectRevert("FaultyAYCAdapter: cannot pay");
        core.stepAdapterCap(address(venue), 10e6);
        assertEq(_cap(venue), 0, "the venue stays closed");
    }

    function test_stepAdapterCap_reopeningNeedsATrustedRead() public {
        _deployed();
        core.stepAdapterCap(address(venue), 0);
        vm.warp(vm.getBlockTimestamp() + 30 days);

        uint256 old = vm.getBlockTimestamp() - 21 days - 1;
        venue.setPriceUpdatedAt(old);
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__StaleVenue.selector, venue, old, 21 days));
        core.stepAdapterCap(address(venue), 10e6);

        venue.setUnreadable(true);
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__UnreadableVenue.selector, venue));
        core.stepAdapterCap(address(venue), 10e6);
    }

    function test_stepAdapterCap_reopeningBelowTheWatermarkPaysNothing() public {
        _deployed();
        core.stepAdapterCap(address(venue), 0);
        venue.lose(10_000e6);
        uint256 idle = asset.balanceOf(address(core));

        vm.warp(vm.getBlockTimestamp() + WINDOW);
        core.stepAdapterCap(address(venue), 10e6);
        assertEq(asset.balanceOf(address(core)), idle, "idle");
        assertEq(core.aycValue(), DEPLOYED - 10_000e6, "the loss still marks");
    }

    /// @dev `fund` reads the venue raw, so it pays out every dollar the venue holds, including a
    /// gain the books never took. Once empty, the venue can leave the set.
    function test_fund_paysOutAZeroCapVenueInFull() public {
        _deployed();
        core.stepAdapterCap(address(venue), 0);
        asset.mint(address(venue), DONATION);
        uint256 idle = asset.balanceOf(address(core));

        core.fund(idle + DEPLOYED + DONATION);

        assertEq(asset.balanceOf(address(core)), idle + DEPLOYED + DONATION, "idle");
        assertEq(asset.balanceOf(address(venue)), 0, "venue");
        assertEq(core.aycMarked(address(venue)), 0, "watermark");
        core.delistAdapter(address(venue));
        assertEq(core.adapterCount(), 1);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      The ramp invariant                    */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Any sequence of steps and waits: a step succeeds exactly when the model allows it. A cut
    /// always passes, and a raise needs a full window, at most one step, and at most the ceiling.
    function test_fuzz_stepAdapterCap_noSequenceOutrunsTheRamp(uint256[12] calldata caps, uint256[12] calldata gaps)
        public
    {
        _list(core, venue, 0);
        uint256 cap;
        uint256 raisedAt = vm.getBlockTimestamp();
        for (uint256 i = 0; i < caps.length; i++) {
            vm.warp(vm.getBlockTimestamp() + bound(gaps[i], 0, 2 * WINDOW));
            uint256 newCap = bound(caps[i], 0, cap + 2 * STEP);
            bool allowed = newCap <= cap
                || (vm.getBlockTimestamp() >= raisedAt + WINDOW && newCap <= CEILING && newCap - cap <= STEP);

            try core.stepAdapterCap(address(venue), newCap) {
                assertTrue(allowed, "a step the ramp forbids passed");
                if (newCap > cap) raisedAt = vm.getBlockTimestamp();
                cap = newCap;
            } catch {
                assertFalse(allowed, "a step the ramp allows failed");
            }
            assertLe(_cap(venue), CEILING, "the cap passed the ceiling");
            assertEq(_cap(venue), cap);
        }
    }
}
