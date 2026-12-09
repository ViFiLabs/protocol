// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {
    AycLib,
    AYC_GAIN_BPS,
    AYC_GAIN_ELAPSED_CAP,
    AYC_GAIN_RATE_MAX_BPS,
    AYC_GAIN_RATE_MIN_BPS,
    AYC_GAIN_YEAR
} from "src/lib/AycLib.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {IBaseAYCAdapter} from "src/interfaces/IBaseAYCAdapter.sol";
import {AycMarkOrderHarness} from "test/AYCMarkOrder.t.sol";
import {AdapterAssetMock, BaseAYCAdapterHarness} from "test/utils/BaseAYCAdapterHarness.sol";
import {FaultyAYCAdapter} from "test/utils/FaultyAYCAdapter.sol";

/// @dev The suite's ledger harness with a listing that names the gain rate, and a read of a venue's clock
contract GainRateHarness is AycMarkOrderHarness {
    constructor(IERC20 _usdc) AycMarkOrderHarness(_usdc) {}

    function listWithRate(address venue, uint256 cap, uint256 gainBps, uint256 rateBps) external {
        AycLib.listAdapter(
            registry,
            marked,
            venue,
            DataTypes.AdmissionParams(cap, gainBps, rateBps, 21 days, 7 days, LIGHT_READ_GAS, LIGHT_WRITE_GAS),
            7 days
        );
    }

    function markedAtOf(address venue) external view returns (uint256) {
        return AycLib.aycStore().markedAt[venue];
    }

    /// @dev A second live currency, so that a gain splits over two escrows and the floored shares leave a residue
    function addSecondCurrency(uint256 escrowAmount) external {
        currencyIds.push(SECOND_ID);
        currencies[SECOND_ID].sU = escrowAmount;
    }
}

/// @notice The per-venue gain rate: the listing range, the clock, and how much one mark books. The figures here are
/// computed from the rule written out in the test, never from the library's own helper
/// @dev One venue of 100 USDC, with a wide gain ceiling so that only the rate binds. The ledger holds exactly the
/// venue's value as claims, so a gain has backing slack and a loss reaches the float
contract AycLibGainRateTest is Test {
    uint256 internal constant START = 1_700_000_000;
    uint256 internal constant PRINCIPAL = 100e6;
    uint256 internal constant ESCROW = 90e6;
    uint256 internal constant FLOAT = 10e6;
    uint256 internal constant WIDE_CEILING = 10_000;
    uint256 internal constant RATE = 2_000;
    uint256 internal constant YEAR = 365 days;
    uint256 internal constant CAP = 7 days;
    uint256 internal constant BPS = 10_000;
    bytes4 internal constant RATE_OUT_OF_RANGE = bytes4(keccak256("AYC__GainRateOutOfRange(uint256)"));

    AdapterAssetMock internal asset;
    GainRateHarness internal metaVifi;
    BaseAYCAdapterHarness internal venue;

    function setUp() public {
        vm.warp(START);
        asset = new AdapterAssetMock();
        metaVifi = new GainRateHarness(IERC20(address(asset)));
        venue = new BaseAYCAdapterHarness(address(metaVifi), address(asset));
        asset.mint(address(metaVifi), PRINCIPAL);
        metaVifi.listWithRate(address(venue), PRINCIPAL, WIDE_CEILING, RATE);
        metaVifi.deploy(address(venue), PRINCIPAL);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                          Helpers                           */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The rule, written out: base at the rate for the elapsed time counted up to the cap, over a year, rounded
    /// down
    function _allowance(uint256 base, uint256 elapsed) internal pure returns (uint256) {
        return Math.mulDiv(base, RATE * Math.min(elapsed, CAP), BPS * YEAR);
    }

    function _earn(uint256 amount) internal {
        asset.mint(address(venue), amount);
    }

    function _unrecognized() internal view returns (uint256) {
        return venue.valuationInUSDC() - metaVifi.markedOf(address(venue));
    }

    function _markAfter(uint256 elapsed) internal returns (uint256 y) {
        vm.warp(vm.getBlockTimestamp() + elapsed);
        y = metaVifi.mark();
    }

    function _newVenue() internal returns (BaseAYCAdapterHarness other) {
        other = new BaseAYCAdapterHarness(address(metaVifi), address(asset));
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      The compiled range                    */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_constants_matchTheRuling() public pure {
        assertEq(AYC_GAIN_RATE_MIN_BPS, 1_000);
        assertEq(AYC_GAIN_RATE_MAX_BPS, 5_000);
        assertEq(AYC_GAIN_ELAPSED_CAP, 7 days);
        assertEq(AYC_GAIN_YEAR, 365 days);
        assertEq(AYC_GAIN_BPS, 10_000);
    }

    function test_listAdapter_acceptsEachEndOfTheRange() public {
        BaseAYCAdapterHarness low = _newVenue();
        BaseAYCAdapterHarness high = _newVenue();
        metaVifi.listWithRate(address(low), 1e6, WIDE_CEILING, AYC_GAIN_RATE_MIN_BPS);
        metaVifi.listWithRate(address(high), 1e6, WIDE_CEILING, AYC_GAIN_RATE_MAX_BPS);
        assertEq(metaVifi.admissionParams(address(low)).maxGainRateBps, 1_000);
        assertEq(metaVifi.admissionParams(address(high)).maxGainRateBps, 5_000);
    }

    function test_listAdapter_revertsJustBelowTheRange() public {
        BaseAYCAdapterHarness other = _newVenue();
        vm.expectRevert(abi.encodeWithSelector(RATE_OUT_OF_RANGE, 999));
        metaVifi.listWithRate(address(other), 1e6, WIDE_CEILING, 999);
    }

    function test_listAdapter_revertsJustAboveTheRange() public {
        BaseAYCAdapterHarness other = _newVenue();
        vm.expectRevert(abi.encodeWithSelector(RATE_OUT_OF_RANGE, 5_001));
        metaVifi.listWithRate(address(other), 1e6, WIDE_CEILING, 5_001);
    }

    function test_listAdapter_revertsForZeroAndForTheMaximumWord() public {
        BaseAYCAdapterHarness other = _newVenue();
        vm.expectRevert(abi.encodeWithSelector(RATE_OUT_OF_RANGE, 0));
        metaVifi.listWithRate(address(other), 1e6, WIDE_CEILING, 0);
        vm.expectRevert(abi.encodeWithSelector(RATE_OUT_OF_RANGE, type(uint256).max));
        metaVifi.listWithRate(address(other), 1e6, WIDE_CEILING, type(uint256).max);
    }

    /// @dev Every rate outside the range reverts with the exact error and its value, and every rate inside lists
    function test_fuzz_listAdapter_admitsExactlyTheRange(uint256 rateSeed) public {
        uint256 rate = bound(rateSeed, 0, 10_000);
        BaseAYCAdapterHarness other = _newVenue();
        if (rate < AYC_GAIN_RATE_MIN_BPS || rate > AYC_GAIN_RATE_MAX_BPS) {
            vm.expectRevert(abi.encodeWithSelector(RATE_OUT_OF_RANGE, rate));
            metaVifi.listWithRate(address(other), 1e6, WIDE_CEILING, rate);
        } else {
            metaVifi.listWithRate(address(other), 1e6, WIDE_CEILING, rate);
            assertEq(metaVifi.admissionParams(address(other)).maxGainRateBps, rate);
        }
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                         The clock                          */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_listAdapter_startsTheClockAtTheListing() public {
        BaseAYCAdapterHarness other = _newVenue();
        vm.warp(START + 3 days);
        metaVifi.listWithRate(address(other), 1e6, WIDE_CEILING, RATE);
        assertEq(metaVifi.markedAtOf(address(other)), START + 3 days);
    }

    function test_markYield_stampsAVenueItReads() public {
        vm.warp(START + 2 days);
        metaVifi.mark();
        assertEq(metaVifi.markedAtOf(address(venue)), START + 2 days);
    }

    /// @dev The first deposit into an empty venue starts its clock, so the days it sat empty earn no allowance. A
    /// second deposit into a funded venue leaves the clock where the last mark put it
    function test_deployIdle_theFirstDepositStartsTheClockAndALaterOneDoesNot() public {
        BaseAYCAdapterHarness other = _newVenue();
        metaVifi.listWithRate(address(other), 10e6, WIDE_CEILING, RATE);
        vm.warp(START + 30 days);
        asset.mint(address(metaVifi), 10e6);
        metaVifi.deploy(address(other), 4e6);
        assertEq(metaVifi.markedAtOf(address(other)), START + 30 days, "the position's first deposit stamps");

        vm.warp(START + 31 days);
        metaVifi.deploy(address(other), 4e6);
        assertEq(metaVifi.markedAtOf(address(other)), START + 30 days, "a deposit into a funded venue does not");
    }

    /// @dev A venue that answers nothing is not stamped, so the silence counts toward its allowance when it answers
    function test_markYield_aSilentVenueIsNotStampedAndItsSilenceCounts() public {
        FaultyAYCAdapter faulty = new FaultyAYCAdapter(address(metaVifi), address(asset));
        asset.mint(address(metaVifi), 10e6);
        metaVifi.listWithRate(address(faulty), 10e6, WIDE_CEILING, RATE);
        metaVifi.deploy(address(faulty), 10e6);
        uint256 stamped = metaVifi.markedAtOf(address(faulty));

        faulty.setUnreadable(true);
        vm.warp(stamped + 3 days);
        metaVifi.mark();
        assertEq(metaVifi.markedAtOf(address(faulty)), stamped, "a silent venue keeps its clock");

        faulty.setUnreadable(false);
        asset.mint(address(faulty), 5e6);
        vm.warp(stamped + 5 days);
        uint256 y = metaVifi.mark();
        assertEq(y, _allowance(10e6, 5 days), "five days count, the silent ones included");
        assertEq(metaVifi.markedAtOf(address(faulty)), stamped + 5 days);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*              What one mark books: the bound                */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚•´.°:°•.°+.*•´.*:*/

    /// @dev In the block of the deposit no time has passed, so nothing books and the whole gain stays unrecognized
    function test_markYield_booksNothingWithNoTimeElapsed() public {
        _earn(5e6);
        assertEq(metaVifi.mark(), 0);
        assertEq(metaVifi.markedOf(address(venue)), PRINCIPAL, "the watermark did not move");
        assertEq(_unrecognized(), 5e6, "the gain stays for a later mark");
        assertEq(metaVifi.escrow(), ESCROW);
    }

    function test_markYield_booksExactlyTheAllowanceOfAGainAboveIt() public {
        uint256 bound = _allowance(PRINCIPAL, 1 days);
        assertGt(bound, 1, "fixture: the bound is a real figure");
        _earn(5e6);
        assertEq(_markAfter(1 days), bound);
        assertEq(metaVifi.markedOf(address(venue)), PRINCIPAL + bound);
        assertEq(_unrecognized(), 5e6 - bound, "the rest stays unrecognized");
        assertEq(metaVifi.escrow(), ESCROW + bound, "and only the bound reached the escrow");
    }

    /// @dev A gain one unit below the bound books in full, at the bound books in full, one above books the bound
    function test_markYield_aGainOneBelowTheBoundBooksInFull() public {
        uint256 bound = _allowance(PRINCIPAL, 1 days);
        _earn(bound - 1);
        assertEq(_markAfter(1 days), bound - 1);
        assertEq(_unrecognized(), 0);
    }

    function test_markYield_aGainAtTheBoundBooksInFull() public {
        uint256 bound = _allowance(PRINCIPAL, 1 days);
        _earn(bound);
        assertEq(_markAfter(1 days), bound);
        assertEq(_unrecognized(), 0);
    }

    function test_markYield_aGainOneAboveTheBoundBooksTheBound() public {
        uint256 bound = _allowance(PRINCIPAL, 1 days);
        _earn(bound + 1);
        assertEq(_markAfter(1 days), bound);
        assertEq(_unrecognized(), 1);
    }

    /// @dev The bound rounds down: a venue whose allowance is below one unit books nothing
    function test_markYield_theBoundRoundsDown() public {
        // 100e6 * 2000 * 1 / (10_000 * 365 days) is far below one unit for one second
        assertEq(_allowance(PRINCIPAL, 1), 0);
        _earn(5e6);
        assertEq(_markAfter(1), 0);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                  The elapsed time and its cap              */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚•´.°:°•.°+.*•´.*:*/

    function test_markYield_belowTheCapTheElapsedTimeCountsInFull() public {
        _earn(5e6);
        assertLt(_allowance(PRINCIPAL, CAP - 1 days), _allowance(PRINCIPAL, CAP), "fixture: below the cap is less");
        assertEq(_markAfter(CAP - 1 days), _allowance(PRINCIPAL, CAP - 1 days));
    }

    function test_markYield_atTheCapTheElapsedTimeCountsInFull() public {
        _earn(5e6);
        assertEq(_markAfter(CAP), _allowance(PRINCIPAL, CAP));
    }

    function test_markYield_aboveTheCapOnlyTheCapCounts() public {
        _earn(5e6);
        assertEq(_markAfter(CAP + 1), _allowance(PRINCIPAL, CAP));
    }

    function test_markYield_aMonthOfSilenceStillBooksOnlyTheCap() public {
        _earn(5e6);
        assertEq(_markAfter(30 days), _allowance(PRINCIPAL, CAP));
        assertEq(metaVifi.markedOf(address(venue)), PRINCIPAL + _allowance(PRINCIPAL, CAP));
    }

    /// @dev The allowance of an interval is not saved up: two marks, a day apart, book a day each
    function test_markYield_theAllowanceIsNotSavedUpAcrossMarks() public {
        _earn(5e6);
        uint256 first = _markAfter(1 days);
        uint256 second = _markAfter(1 days);
        assertEq(first, _allowance(PRINCIPAL, 1 days));
        assertEq(second, _allowance(PRINCIPAL + first, 1 days));
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*             The base: watermark against principal          */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚•´.°:°•.°+.*•´.*:*/

    /// @dev Booked gain lifts the watermark above the principal, and the next allowance is taken on the watermark
    function test_markYield_theBaseIsTheWatermarkWhenItIsAboveThePrincipal() public {
        _earn(5e6);
        uint256 first = _markAfter(CAP);
        uint256 second = _markAfter(CAP);
        assertEq(second, _allowance(PRINCIPAL + first, CAP));
        assertGt(second, first, "a larger base allows more");
    }

    /// @dev A booked loss lowers the watermark below the principal, and the allowance is taken on the principal
    function test_markYield_theBaseIsThePrincipalWhenTheWatermarkIsBelowIt() public {
        uint256 loss = 4e6;
        asset.burn(address(venue), loss);
        assertEq(metaVifi.mark(), 0, "a loss books no gain");
        assertEq(
            metaVifi.markedOf(address(venue)), PRINCIPAL - loss, "the loss moved the watermark below the principal"
        );

        _earn(loss + 5e6);
        uint256 y = _markAfter(CAP);
        assertEq(y, _allowance(PRINCIPAL, CAP), "the principal is the base");
        assertGt(y, _allowance(PRINCIPAL - loss, CAP), "and a larger base than the watermark");
    }

    /// @dev A venue at a watermark of zero still books: its base is the principal
    function test_markYield_aVenueAtAZeroWatermarkStillBooks() public {
        metaVifi.forceMarked(address(venue), 0);
        _earn(5e6);
        uint256 y = _markAfter(CAP);
        assertEq(y, _allowance(PRINCIPAL, CAP));
        assertGt(y, 0);
        assertEq(metaVifi.markedOf(address(venue)), y);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     Losses are not bounded                 */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚•´.°:°•.°+.*•´.*:*/

    /// @dev A loss books at once, in the block of the deposit, whatever the rate and the elapsed time
    function test_markYield_aLossBooksAtOnceWithNoTimeElapsed() public {
        uint256 loss = FLOAT / 2;
        asset.burn(address(venue), loss);
        metaVifi.mark();
        assertEq(metaVifi.aU(), FLOAT - loss, "the float took the whole loss");
        assertEq(metaVifi.markedOf(address(venue)), PRINCIPAL - loss);
    }

    function test_fuzz_markYield_aLossBooksInFullAtAnyElapsedTime(uint256 lossSeed, uint256 elapsedSeed) public {
        uint256 loss = bound(lossSeed, 1, FLOAT);
        uint256 elapsed = bound(elapsedSeed, 0, 400 days);
        asset.burn(address(venue), loss);
        vm.warp(vm.getBlockTimestamp() + elapsed);
        metaVifi.mark();
        assertEq(metaVifi.aU(), FLOAT - loss);
        assertEq(metaVifi.markedOf(address(venue)), PRINCIPAL - loss);
    }

    /// @dev A deferred gain is slack: a later fall that stays above the watermark books nothing and moves no bucket
    function test_markYield_aDeferredGainAbsorbsALaterFall() public {
        _earn(5e6);
        uint256 first = _markAfter(1 days);
        uint256 unrecognized = _unrecognized();
        asset.burn(address(venue), unrecognized - 1);
        assertEq(metaVifi.mark(), 0, "the venue still reads above its watermark: no gain, no loss");
        assertEq(metaVifi.aU(), FLOAT, "no bucket moved");
        assertEq(metaVifi.markedOf(address(venue)), PRINCIPAL + first);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                  The deferred gain books in full           */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚•´.°:°•.°+.*•´.*:*/

    /// @dev One large gain books across marks, each within its allowance, and the sum is the whole gain, once
    function test_markYield_aDeferredGainBooksInFullAndOnce() public {
        uint256 gain = 3e6;
        _earn(gain);
        uint256 total;
        uint256 marks;
        while (_unrecognized() != 0) {
            uint256 base = Math.max(metaVifi.markedOf(address(venue)), venue.principal());
            uint256 y = _markAfter(CAP);
            assertLe(y, _allowance(base, CAP), "no mark books past its allowance");
            assertGt(y, 0, "each mark makes progress");
            total += y;
            marks++;
            assertLt(marks, 40, "the loop ends");
        }
        assertEq(total, gain, "the sum booked is the whole gain");
        assertEq(metaVifi.escrow(), ESCROW + gain, "and the escrow holds it once");
        assertEq(metaVifi.mark(), 0, "nothing is left to book");
        assertGt(marks, 1, "it took more than one mark");
    }

    /// @dev A payout that realises part of a deferred gain carries only the part above the watermark. The mark books
    /// that carry and the rest of the venue's gain under its bound, and the total is the real gain, once. The first
    /// venue cannot pay, so the payout reaches the second
    function test_markYield_aPayoutThatRealisesADeferredGainBooksItOnce() public {
        GainRateHarness c = new GainRateHarness(IERC20(address(asset)));
        FaultyAYCAdapter first = new FaultyAYCAdapter(address(c), address(asset));
        FaultyAYCAdapter second = new FaultyAYCAdapter(address(c), address(asset));
        asset.mint(address(c), 100e6);
        c.listWithRate(address(first), 78e6, WIDE_CEILING, RATE);
        c.listWithRate(address(second), 22e6, WIDE_CEILING, RATE);
        c.deploy(address(first), 78e6);
        c.deploy(address(second), 22e6);
        first.setCannotPay(true);

        uint256 gain = 5e6;
        asset.mint(address(second), gain);
        vm.warp(vm.getBlockTimestamp() + 1 days);
        uint256 booked = c.mark();
        assertEq(booked, _allowance(22e6, 1 days), "the deferred gain books its allowance first");

        uint256 pull = 22_500_000;
        c.pay(pull);
        uint256 carried = c.pendingGain();
        assertEq(carried, pull - (22e6 + booked), "the pull above the watermark is carried");
        assertEq(booked + carried + c.valueGap(address(second)), gain, "booked, carried and unbooked are the gain");

        // The carry books at the next mark whatever the bound; the venue's own remainder follows its bound, over a
        // base that fell with the pull. No mark loses a unit or counts one twice.
        vm.warp(vm.getBlockTimestamp() + CAP);
        booked += c.mark();
        assertEq(c.pendingGain(), 0, "the carry is booked");
        assertGe(booked, 12_054 + carried, "and it books past the venue's own allowance");
        assertEq(booked + c.valueGap(address(second)), gain, "booked and unbooked are the gain");
        for (uint256 i = 0; i < 10; i++) {
            vm.warp(vm.getBlockTimestamp() + CAP);
            booked += c.mark();
            assertEq(booked + c.valueGap(address(second)), gain, "the gain is neither lost nor counted twice");
        }
        assertEq(c.escrow() + pull - ESCROW, booked, "the escrow holds what was booked, once");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                           Fuzz                             */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚•´.°:°•.°+.*•´.*:*/

    /// @dev For any gain and any elapsed time, one mark books the smaller of the gain and the rule's bound, never
    /// more, and the watermark moves by exactly that
    function test_fuzz_markYield_booksTheSmallerOfTheGainAndTheBound(uint256 gainSeed, uint256 elapsedSeed) public {
        uint256 gain = bound(gainSeed, 0, PRINCIPAL);
        uint256 elapsed = bound(elapsedSeed, 0, 400 days);
        _earn(gain);
        uint256 bound_ = _allowance(PRINCIPAL, elapsed);
        uint256 y = _markAfter(elapsed);
        assertLe(y, bound_, "no mark books past the bound");
        assertEq(y, Math.min(gain, bound_), "the mark books the smaller of the two");
        assertEq(metaVifi.markedOf(address(venue)), PRINCIPAL + y);
        assertEq(_unrecognized(), gain - y, "the rest is kept");
    }

    /// @dev The bound scales with the listed rate: the same gain and elapsed time book more at a higher rate
    function test_fuzz_markYield_theBoundFollowsTheListedRate(uint256 rateSeed, uint256 elapsedSeed) public {
        uint256 rate = bound(rateSeed, AYC_GAIN_RATE_MIN_BPS, AYC_GAIN_RATE_MAX_BPS);
        uint256 elapsed = bound(elapsedSeed, 1 days, 30 days);
        BaseAYCAdapterHarness other = _newVenue();
        asset.mint(address(metaVifi), 10e6);
        metaVifi.listWithRate(address(other), 10e6, WIDE_CEILING, rate);
        metaVifi.deploy(address(other), 10e6);
        asset.mint(address(other), 5e6);
        vm.warp(vm.getBlockTimestamp() + elapsed);
        uint256 y = metaVifi.mark();
        uint256 expected = Math.mulDiv(10e6, rate * Math.min(elapsed, CAP), BPS * YEAR);
        assertEq(y, expected, "only the second venue has a gain, and it books at its own rate");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                 What the clock and the base do             */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev A mark that books a loss stamps the clock, so a gain a day later counts one day and not four
    function test_markYield_aLossMarkStampsTheClock() public {
        vm.warp(START + 3 days);
        asset.burn(address(venue), 1e6);
        metaVifi.mark();
        assertEq(metaVifi.markedAtOf(address(venue)), START + 3 days, "the loss mark stamped");
        _earn(5e6);
        uint256 y = _markAfter(1 days);
        assertEq(y, _allowance(PRINCIPAL, 1 days), "one day counts, not four");
    }

    /// @dev A principal read that fails counts as zero, so the base is the watermark and the mark books less
    function test_markYield_aFailedPrincipalReadFallsBackToTheWatermark() public {
        asset.burn(address(venue), 4e6);
        metaVifi.mark();
        assertEq(metaVifi.markedOf(address(venue)), PRINCIPAL - 4e6);
        _earn(9e6);
        vm.mockCallRevert(address(venue), abi.encodeWithSelector(IBaseAYCAdapter.principal.selector), "");
        uint256 y = _markAfter(CAP);
        vm.clearMockedCalls();
        assertEq(y, _allowance(PRINCIPAL - 4e6, CAP), "the base is the watermark");
        assertLt(y, _allowance(PRINCIPAL, CAP), "less than on the principal");
    }

    /// @dev A deposit into a venue whose watermark is zero restarts its clock even when the venue holds a position,
    /// so the next allowance counts from that deposit
    function test_deploy_aDepositIntoAZeroWatermarkVenueWithAPositionRestartsTheClock() public {
        BaseAYCAdapterHarness other = _newVenue();
        asset.mint(address(metaVifi), 10e6);
        metaVifi.listWithRate(address(other), 10e6, WIDE_CEILING, RATE);
        metaVifi.deploy(address(other), 4e6);
        metaVifi.forceMarked(address(other), 0);
        asset.mint(address(other), 1e6);
        vm.warp(START + 6 days);
        metaVifi.deploy(address(other), 1e6);
        assertEq(metaVifi.markedAtOf(address(other)), START + 6 days, "the deposit restarted the clock");
        uint256 before = metaVifi.markedOf(address(other));
        _markAfter(1 days);
        assertEq(metaVifi.markedOf(address(other)) - before, _allowance(5e6, 1 days), "one day on the principal books");
    }

    /// @dev The watermark moves by the amount credited to the escrows, not by the gain the mark meant to book: when
    /// the floored shares of two escrows leave a unit, that unit stays unrecognized and is booked at a later mark
    function test_markYield_theWatermarkMovesByTheCreditedAmount() public {
        metaVifi.addSecondCurrency(30e6);
        asset.mint(address(metaVifi), 30e6);
        _earn(1e6);
        uint256 allowance = _allowance(PRINCIPAL, 1 days);
        uint256 y = _markAfter(1 days);
        assertLt(y, allowance, "the floored shares left a residue");
        assertEq(metaVifi.markedOf(address(venue)), PRINCIPAL + y, "the watermark followed the credit");
        assertEq(_unrecognized(), 1e6 - y, "the residue is still in the venue");
    }
}
