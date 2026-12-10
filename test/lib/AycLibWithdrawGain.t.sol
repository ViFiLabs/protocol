// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {AYC_WITHDRAW_FRICTION_MAX} from "src/interfaces/IBaseAYCAdapter.sol";
import {IAYCRegistry} from "src/interfaces/core/IAYCRegistry.sol";
import {AycLib, AYC_GAIN_RATE_MAX_BPS} from "src/lib/AycLib.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {TEST_READ_GAS, TEST_WRITE_GAS} from "test/utils/AycCaps.sol";
import {AycMarkOrderHarness} from "test/AYCMarkOrder.t.sol";
import {AdapterAssetMock} from "test/utils/BaseAYCAdapterHarness.sol";
import {HarvestOnWithdrawAdapter} from "test/utils/HarvestOnWithdrawAdapter.sol";

/// @dev The suite's ledger harness with its claims settable, so a pull can take a whole venue
contract WithdrawGainHarness is AycMarkOrderHarness {
    constructor(IERC20 _usdc) AycMarkOrderHarness(_usdc) {}

    /// @dev Lists the venue at the fastest admitted gain rate, so the weekly marks of a test book a carried gain in
    /// few weeks
    function listFast(address venue, uint256 cap, uint256 gainBps) external {
        AycLib.listAdapter(
            registry,
            marked,
            venue,
            DataTypes.AdmissionParams(
                cap, gainBps, AYC_GAIN_RATE_MAX_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS
            ),
            7 days
        );
    }

    function setClaims(uint256 escrowAmount, uint256 floatAmount) external {
        currencies[ID].sU = escrowAmount;
        aU = floatAmount;
    }
}

/// @notice A venue that recognises a gain inside its withdrawal: the part of a pull that the venue's valuation did not
/// fall by is carried into pendingGain, so that the next mark books it once
abstract contract WithdrawGainBase is Test {
    uint256 internal constant PRINCIPAL = 100e6;
    uint256 internal constant ESCROW = 90e6;
    uint256 internal constant FLOAT = 10e6;
    uint256 internal constant PULL = 10e6;

    AdapterAssetMock internal asset;
    WithdrawGainHarness internal metaVifi;
    HarvestOnWithdrawAdapter internal venue;

    function _gainBps() internal pure virtual returns (uint256);

    function setUp() public virtual {
        asset = new AdapterAssetMock();
        metaVifi = new WithdrawGainHarness(IERC20(address(asset)));
        venue = new HarvestOnWithdrawAdapter(address(metaVifi), address(asset));
        asset.mint(address(metaVifi), PRINCIPAL);
        metaVifi.listFast(address(venue), PRINCIPAL, _gainBps());
        metaVifi.deploy(address(venue), PRINCIPAL);
        assertEq(venue.valuationInUSDC(), PRINCIPAL);
        assertEq(asset.balanceOf(address(metaVifi)), 0, "a payout must pull the venue");
    }

    /// @dev Gain credited to the escrow so far, given that pulled USDC has already left it
    function _booked(uint256 paid) internal view returns (uint256) {
        return metaVifi.escrow() + paid - ESCROW;
    }

    /// @dev Marks a week apart until a mark books nothing more, and returns the total booked: the venue's gain books
    /// no faster than its gain rate allows, so what a pull carried and what the venue still shows book over weeks
    function _markAll() internal returns (uint256 total) {
        for (uint256 week = 0; week < 200; week++) {
            vm.warp(vm.getBlockTimestamp() + 7 days);
            uint256 y = metaVifi.mark();
            total += y;
            if (y == 0) break;
        }
    }
}

/// @notice The gain ceiling is wide here, so only the carry rule is under test
contract AycLibWithdrawGainTest is WithdrawGainBase {
    function _gainBps() internal pure override returns (uint256) {
        return 10_000;
    }

    function test_pull_carriesAHiddenGainOfThree() public {
        venue.setHiddenGain(3);
        metaVifi.pay(PULL);
        assertEq(metaVifi.pendingGain(), 3, "three raw units clear the friction bound");
        assertEq(metaVifi.markedOf(address(venue)), venue.valuationInUSDC(), "the watermark follows the valuation");
        assertEq(metaVifi.mark(), 3, "the next mark books the carried gain");
        assertEq(metaVifi.pendingGain(), 0);
        assertEq(metaVifi.mark(), 0, "and only once");
        assertEq(_booked(PULL), 3);
    }

    function test_pull_doesNotCarryAHiddenGainOfTwo() public {
        assertEq(AYC_WITHDRAW_FRICTION_MAX, 2);
        venue.setHiddenGain(2);
        metaVifi.pay(PULL);
        assertEq(metaVifi.pendingGain(), 0, "two raw units are inside the friction bound");
        assertEq(metaVifi.mark(), 0);
        assertEq(_booked(PULL), 0);
    }

    function test_pull_doesNotCarryWhenTheValuationFellByWhatWasPaid() public {
        metaVifi.pay(PULL);
        assertEq(metaVifi.pendingGain(), 0);
        assertEq(metaVifi.mark(), 0);
    }

    /// @dev Each hidden gain up to the pull, at both sides of the bound, is carried exactly when it clears it
    function test_fuzz_pull_carriesAHiddenGainExactlyAboveTheFrictionBound(uint256 gainSeed) public {
        uint256 hidden = bound(gainSeed, 0, PULL);
        uint256 expected = hidden > AYC_WITHDRAW_FRICTION_MAX ? hidden : 0;
        venue.setHiddenGain(hidden);
        metaVifi.pay(PULL);
        assertEq(metaVifi.pendingGain(), expected, "carried above the bound only");
        assertEq(metaVifi.mark(), expected);
        assertEq(metaVifi.mark(), 0);
        assertEq(_booked(PULL), expected);
    }

    /// @dev A gain larger than the pull: the pull's part is carried, and what stays in the venue shows as a gain
    /// over the watermark, so the two together are booked once
    function test_pull_aGainAboveThePullIsSplitBetweenThePendingGainAndTheMark() public {
        venue.setHiddenGain(15e6);
        metaVifi.pay(PULL);
        assertEq(metaVifi.pendingGain(), PULL, "the pull's part is carried");
        assertEq(metaVifi.markedOf(address(venue)), PRINCIPAL, "no value was consumed");
        assertEq(_markAll(), 15e6, "carried part and the mark's part together");
        assertEq(metaVifi.mark(), 0);
        assertEq(_booked(PULL), 15e6);
    }

    /// @dev A gain the venue already showed above its watermark and a hidden gain, over two pulls: the escrow is
    /// credited the sum of what the venue recognised, whichever way the pulls fall, except that a hidden gain inside
    /// the friction bound stays unbooked
    /// Run count capped per profile: a run books its gains over weekly marks, and 1,000 runs of this suite took 40 s
    /// forge-config: default.fuzz.runs = 256
    /// forge-config: pr.fuzz.runs = 256
    /// forge-config: ci.fuzz.runs = 256
    /// forge-config: nightly.fuzz.runs = 256
    function test_fuzz_pull_visibleAndHiddenGainsBookOnceOverTwoPulls(
        uint256 visibleSeed,
        uint256 firstHiddenSeed,
        uint256 secondHiddenSeed,
        uint256 firstPullSeed,
        uint256 secondPullSeed
    ) public {
        uint256 visible = bound(visibleSeed, 0, 15e6);
        uint256 firstHidden = bound(firstHiddenSeed, 0, 7e6);
        uint256 secondHidden = bound(secondHiddenSeed, 0, 7e6);
        uint256 firstPull = bound(firstPullSeed, 1e6, 40e6);
        uint256 secondPull = bound(secondPullSeed, 1e6, 40e6);
        uint256 expected = visible + (firstHidden > 2 ? firstHidden : 0) + (secondHidden > 2 ? secondHidden : 0);

        asset.mint(address(venue), visible);
        venue.setHiddenGain(firstHidden);
        metaVifi.pay(firstPull);
        venue.setHiddenGain(secondHidden);
        metaVifi.pay(secondPull);
        _markAll();
        assertEq(metaVifi.mark(), 0, "a second mark books nothing");
        assertEq(_booked(firstPull + secondPull), expected, "each gain is booked once");
        assertEq(metaVifi.pendingGain(), 0);
    }

    /// @dev Marking first and paying second books the same total, when the hidden gain clears the bound
    /// Run count capped per profile, see the test above
    /// forge-config: default.fuzz.runs = 256
    /// forge-config: pr.fuzz.runs = 256
    /// forge-config: ci.fuzz.runs = 256
    /// forge-config: nightly.fuzz.runs = 256
    function test_fuzz_pull_payThenMarkEqualsMarkThenPay(uint256 visibleSeed, uint256 hiddenSeed, uint256 pullSeed)
        public
    {
        uint256 visible = bound(visibleSeed, 0, 15e6);
        uint256 hidden = bound(hiddenSeed, 3, 15e6);
        uint256 pull = bound(pullSeed, 1e6, 80e6);

        asset.mint(address(venue), visible);
        uint256 snapshot = vm.snapshotState();

        venue.setHiddenGain(hidden);
        metaVifi.pay(pull);
        _markAll();
        uint256 payFirst = _booked(pull);

        vm.revertToState(snapshot);
        asset.mint(address(venue), hidden); // the same gain, recognised before the pull instead of inside it
        _markAll();
        metaVifi.pay(pull);
        _markAll();
        assertEq(_booked(pull), payFirst, "the order of the pull and the mark does not change what is booked");
        assertEq(payFirst, visible + hidden);
    }

    /// @dev The stated gap: a pull that takes the whole venue sets its basis to zero, so the gain recognised inside
    /// it stays in the venue's shares, worth nothing to the core, until the delisting sweeps it
    function test_pull_aFullPullLeavesAnInsideGainInTheVenue() public {
        metaVifi.setClaims(PRINCIPAL, 0);
        venue.setHiddenGain(7);
        metaVifi.pay(PRINCIPAL);
        assertEq(venue.principal(), 0);
        assertEq(venue.valuationInUSDC(), 0, "the venue values the rest at zero");
        assertEq(asset.balanceOf(address(venue)), 7, "the gain stays in the venue");
        assertEq(metaVifi.pendingGain(), 0, "nothing is carried");
        assertEq(metaVifi.mark(), 0);

        vm.expectEmit(true, false, false, true, address(metaVifi));
        emit IAYCRegistry.AdapterSwept(address(venue), 7);
        metaVifi.delist(address(venue));
        assertEq(asset.balanceOf(address(metaVifi)), 7, "the delisting sweep returns it as idle USDC");
        assertEq(metaVifi.pendingGain(), 0, "and it is not booked as yield");
        assertEq(metaVifi.mark(), 0);
    }

    /// @dev A closed venue books no gain, so a pull from it carries none either
    function test_pull_aClosedVenueCarriesNothing() public {
        metaVifi.closeVenue(address(venue));
        venue.setHiddenGain(10e6);
        metaVifi.pay(PULL);
        assertEq(metaVifi.pendingGain(), 0);
        assertEq(metaVifi.mark(), 0);
        assertEq(_booked(PULL), 0);
    }
}

/// @notice The shipped ceiling of the suite, 20%
contract AycLibWithdrawGainCeilingTest is WithdrawGainBase {
    function _gainBps() internal pure override returns (uint256) {
        return 2_000;
    }

    /// @dev A hidden gain that lifts the venue across the ceiling carries only what the ceiling leaves
    function test_pull_aGainCrossingTheCeilingCarriesOnlyWhatTheCeilingAllows() public {
        asset.mint(address(venue), 15e6); // visible gain: the valuation reads 115e6 of a ceiling of 120e6
        uint256 before_ = venue.valuationInUSDC();
        assertEq(before_, 115e6);
        venue.setHiddenGain(20e6);
        metaVifi.pay(PULL);

        uint256 after_ = venue.valuationInUSDC();
        uint256 principalAfter = venue.principal();
        assertEq(after_, principalAfter + principalAfter * 2_000 / 10_000, "the read is held at the ceiling");
        assertEq(metaVifi.pendingGain(), PULL - (before_ - after_), "the carry is the pull less what the read fell by");
        _markAll();
        assertEq(metaVifi.mark(), 0, "booked once");
        uint256 booked = _booked(PULL);
        assertEq(booked, PULL + after_ - PRINCIPAL, "every unit above the watermark, once");
        assertLe(booked, PRINCIPAL * 2_000 / 10_000, "never above the ceiling on the original basis");
    }

    /// @dev The gain a full pull leaves in an open venue is not lost: a later deposit into the same venue gives it a
    /// basis again, the stranded value reads as gain up to the ceiling, and the next mark books that part once
    function test_pull_aFullPullGapIsBookedByALaterDepositUpToTheCeiling() public {
        uint256 stranded = 7e6;
        metaVifi.setClaims(PRINCIPAL, 0);
        venue.setHiddenGain(stranded);
        metaVifi.pay(PRINCIPAL); // takes the whole venue
        assertEq(venue.principal(), 0);
        assertEq(asset.balanceOf(address(venue)), stranded, "the inside gain stays in the venue");
        assertEq(metaVifi.pendingGain(), 0, "a full pull carries nothing");

        uint256 redeposit = 20e6;
        asset.mint(address(metaVifi), 50e6);
        metaVifi.setClaims(50e6, 0);
        metaVifi.deploy(address(venue), redeposit);
        uint256 ceiling = redeposit + redeposit * 2_000 / 10_000;
        assertEq(venue.valuationInUSDC(), ceiling, "the basis plus the stranded gain, held at the ceiling");
        assertEq(metaVifi.markedOf(address(venue)), redeposit);
        assertEq(_markAll(), ceiling - redeposit, "the marks book the part the ceiling allows");
        assertEq(metaVifi.mark(), 0, "once");
    }

    /// @dev A venue already above its ceiling reads the ceiling before and after, so the pull shows no gap
    function test_pull_aVenueAboveItsCeilingCarriesNothing() public {
        asset.mint(address(venue), 30e6); // the valuation is held at 120e6
        venue.setHiddenGain(5e6);
        metaVifi.pay(PULL);
        assertEq(metaVifi.pendingGain(), 0, "the ceiling holds the value the pull consumed to what it paid");
    }
}
