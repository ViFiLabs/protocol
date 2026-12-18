// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {TEST_GAIN_RATE_BPS, TEST_READ_GAS, TEST_WRITE_GAS} from "test/utils/AycCaps.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {AycFixture} from "test/Ayc.t.sol";
import {BackingBound} from "test/BackingBound.sol";
import {aycFrozenHeldOf} from "test/utils/AycViews.sol";
import {FaultyAYCAdapter} from "test/utils/FaultyAYCAdapter.sol";
import {USDC_TO_WAD} from "src/MetaVifi.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {DataTypes} from "src/utils/DataTypes.sol";

/// @notice A silent venue counts at its watermark, and the mark lets a watermark sit off live value: a
/// fall that slack covers keeps its watermark, and opposite moves in one mark net. The gap between the
/// watermark and the last trusted read is the most that a silent venue can hide, or book twice. These
/// tests check that bound on a Base fork, and that the vault's NAV is the same once the venue answers
/// as it is when the venue never fell silent.
/// @dev Two venues hold 10,000 USDC each. The first gains and the second loses before one mark, so the
/// mark nets them and leaves the first under its live value and the second over it. One venue then goes
/// silent, a later real loss lands on the other, and the silent venue answers again
contract AYCSilentWatermarkTest is AycFixture {
    struct Scenario {
        uint256 gain; // the first venue's gain before the first mark, USDC 6 dp
        uint256 loss; // the second venue's loss before the first mark, USDC 6 dp
        uint256 silent; // the venue that falls silent, 0 or 1
        uint256 laterLoss; // the later real loss, USDC 6 dp
        bool stale; // the silence is a price older than the venue's maximum age, not an unreadable value
    }

    struct Outcome {
        int256 gap; // booked claims minus real holdings, while the venue is silent
        int256 bound; // the silent venue's watermark minus its last trusted read
        uint256 nav; // the exit-value NAV once the venue answers and a mark runs
        uint256 navL; // the spot NAV at the same point
    }

    uint256 internal constant VENUES = 2;
    uint256 internal constant DEPOSIT = 10_000e6;
    uint256 internal constant FREEZE_WINDOW = 7 days;
    uint256 internal constant MAX_PRICE_AGE = 21 days;
    uint256 internal constant GAIN_WINDOW = 7 days; // the wait before the first mark, which counts toward the gain rate in full
    uint256 internal constant GAIN_CEILING = DEPOSIT * TEST_GAIN_RATE_BPS * GAIN_WINDOW / (10_000 * 365 days); // the most one mark books after the wait
    uint256 internal constant MAX_MOVE = DEPOSIT / 2; // a loss the float and the vault's other claims absorb

    // The reported state at the scale of one week's gain allowance: the first venue gains 30, the second loses 18, one
    // mark nets them
    uint256 internal constant POC_GAIN = 30e6;
    uint256 internal constant POC_LOSS = 18e6;

    FaultyAYCAdapter[VENUES] internal venues;
    bytes32 internal id;

    function setUp() public override {
        super.setUp();
        DataTypes.AdmissionParams memory params = DataTypes.AdmissionParams(
            100_000e6, MAX_GAIN_BPS, TEST_GAIN_RATE_BPS, MAX_PRICE_AGE, FREEZE_WINDOW, TEST_READ_GAS, TEST_WRITE_GAS
        );
        // Two default-cap venues are the most a listing admits, so the fixture's Sky venue leaves
        meta.delistAdapter(address(adapter));
        for (uint256 i = 0; i < VENUES; i++) {
            venues[i] = new FaultyAYCAdapter(address(meta), Addresses.USDC);
            _listAboveTheRamp(meta, address(venues[i]), params);
        }
        id = _createNgn();
        for (uint256 i = 0; i < VENUES; i++) {
            meta.deployIdle(address(venues[i]), DEPOSIT);
        }
    }

    /// @dev The USDC the core holds, idle and in every venue. A venue's balance is its value whether or
    /// not it answers
    function _realHoldings() internal view returns (uint256 total) {
        IERC20 usdc = IERC20(Addresses.USDC);
        total = usdc.balanceOf(address(meta)) + adapter.valuationInUSDC();
        for (uint256 i = 0; i < VENUES; i++) {
            total += usdc.balanceOf(address(venues[i]));
        }
    }

    function _booked() internal view returns (uint256) {
        return BackingBound.mU(meta, _ids(id));
    }

    function _gap() internal view returns (int256) {
        return int256(_booked()) - int256(_realHoldings());
    }

    function _watermarkMinusRead(uint256 venue, uint256 lastRead) internal view returns (int256) {
        return int256(meta.aycMarked(address(venues[venue]))) - int256(lastRead);
    }

    /// @dev The first venue gains and the second loses, and one mark books the net
    function _netTheTwoMoves(uint256 gain, uint256 loss) internal {
        vm.warp(vm.getBlockTimestamp() + GAIN_WINDOW);
        fundUSDC(address(venues[0]), IERC20(Addresses.USDC).balanceOf(address(venues[0])) + gain);
        venues[1].lose(loss);
        keeper.markYield();
    }

    function _passTheFreezeWindow() internal {
        vm.warp(block.timestamp + FREEZE_WINDOW + 1);
    }

    /// @dev A venue falls silent either way the core reads it as silent: its value stops answering, or its
    /// price is older than the maximum age. Its balance does not change
    function _fallSilent(FaultyAYCAdapter venue, bool stale) internal {
        if (stale) venue.setPriceUpdatedAt(block.timestamp - MAX_PRICE_AGE - 1);
        else venue.setUnreadable(true);
    }

    function _answerAgain(FaultyAYCAdapter venue, bool stale) internal {
        if (stale) venue.setPriceUpdatedAt(block.timestamp);
        else venue.setUnreadable(false);
    }

    /// @dev One run of a scenario. With `silence` unset the venue never falls silent and every other
    /// step, mark and wait stays the same, so the two runs differ only by the silence
    function _play(Scenario memory s, bool silence) internal returns (Outcome memory o) {
        _netTheTwoMoves(s.gain, s.loss);

        FaultyAYCAdapter silentVenue = venues[s.silent];
        uint256 lastRead = silentVenue.valuationInUSDC();
        if (silence) _fallSilent(silentVenue, s.stale);
        keeper.markYield(); // the first mark that sees the silence starts the freeze window
        _passTheFreezeWindow();
        if (silence) assertEq(aycFrozenHeldOf(meta), 0, "the price doors are open again");

        venues[(s.silent + 1) % VENUES].lose(s.laterLoss);
        keeper.markYield();
        o.gap = _gap();
        o.bound = _watermarkMinusRead(s.silent, lastRead);

        if (silence) _answerAgain(silentVenue, s.stale);
        keeper.markYield();
        o.nav = meta.nav();
        o.navL = meta.navL();
    }

    /// @dev The bounds the fuzz draws from keep every loss inside what the float and the vault's other
    /// claims absorb, so a mark never leaves a shortfall
    function _scenario(uint256 gain, uint256 loss, uint256 silent, uint256 laterLoss, bool stale)
        internal
        pure
        returns (Scenario memory)
    {
        return Scenario({
            gain: bound(gain, 0, GAIN_CEILING),
            loss: bound(loss, 0, MAX_MOVE),
            silent: bound(silent, 0, VENUES - 1),
            laterLoss: bound(laterLoss, 0, MAX_MOVE),
            stale: stale
        });
    }

    /// @dev Cyfrin's state as a scenario: the second venue (index 1) goes silent over its watermark
    function _overMarked(uint256 laterLoss, bool stale) internal pure returns (Scenario memory) {
        return Scenario({gain: POC_GAIN, loss: POC_LOSS, silent: 1, laterLoss: laterLoss, stale: stale});
    }

    /// @notice Over every pair of opposite moves, every silent venue, both ways of falling silent, every
    /// later loss, a silent venue hides no more than its watermark sits over
    /// its last read, and the NAV the vault prices on once the venue answers is the NAV it would have had
    /// with no silence
    /// @dev Unoptimized, 1,000 runs took 2.48 seconds, so the default profile is capped at 256.
    /// forge-config: default.fuzz.runs = 256
    function test_fuzz_silentVenue_hidesNoMoreThanItsWatermarkGapAndTheNavReturns(
        uint256 gain,
        uint256 loss,
        uint256 silent,
        uint256 laterLoss,
        bool stale
    ) public {
        Scenario memory s = _scenario(gain, loss, silent, laterLoss, stale);

        uint256 snapshot = vm.snapshotState();
        Outcome memory withSilence = _play(s, true);
        vm.revertToState(snapshot);
        Outcome memory control = _play(s, false);

        assertLe(withSilence.gap, withSilence.bound, "booked less real holdings exceeds the watermark gap");
        assertEq(withSilence.nav, control.nav, "nav() differs from the run with no silence");
        assertEq(withSilence.navL, control.navL, "navL() differs from the run with no silence");
    }

    /// @notice The bound is tight. A venue that sits over its last read by 18 hides a later loss of
    /// that size in full, a smaller loss in full, and a larger one only up to the 18. It holds whether the
    /// venue went silent by an unreadable value or by a stale price
    function test_silentVenue_overMarkedHidesTheSmallerOfTheLaterLossAndTheGap() public {
        uint256[8] memory losses = [uint256(0), 1, 9e6, 17_999_999, 18e6, 18_000_001, 30e6, MAX_MOVE];
        uint256 snapshot = vm.snapshotState();
        for (uint256 mode = 0; mode < 2; mode++) {
            for (uint256 i = 0; i < losses.length; i++) {
                Outcome memory o = _play(_overMarked(losses[i], mode == 1), true);
                assertEq(o.bound, int256(POC_LOSS), "the silent venue sits over its last read by the loss");
                assertEq(o.gap, int256(Math.min(losses[i], POC_LOSS)), "the hidden loss is the smaller of the two");
                vm.revertToState(snapshot);
                snapshot = vm.snapshotState();
            }
        }
    }

    /// @notice The first PoC with a stale price in place of an unreadable value: the second venue's price
    /// is older than its maximum age, it counts at its watermark, and a real 18 loss on the first venue
    /// goes unbooked up to the gap. The next mark after the price is fresh again books it
    function test_staleVenue_overMarkedHidesALossUpToItsGap() public {
        _netTheTwoMoves(POC_GAIN, POC_LOSS);
        uint256 navBefore = meta.nav();
        uint256 lastRead = venues[1].valuationInUSDC();

        _fallSilent(venues[1], true);
        keeper.markYield();
        _passTheFreezeWindow();
        assertEq(aycFrozenHeldOf(meta), 0, "the price doors are open again");
        venues[0].lose(POC_LOSS);
        keeper.markYield();

        int256 bound = _watermarkMinusRead(1, lastRead);
        assertEq(bound, int256(POC_LOSS), "the stale venue sits over its last read by the loss");
        assertEq(_gap(), bound, "the unbooked loss is the whole gap");
        assertEq(meta.nav(), navBefore, "nav() still counts the loss");

        _answerAgain(venues[1], true);
        keeper.markYield();
        assertEq(_gap(), 0, "the loss is booked once the price is fresh");
        assertEq(navBefore - meta.nav(), POC_LOSS * USDC_TO_WAD, "nav() falls by the real loss");
    }

    /// @notice The first PoC, as a regression on the bound. The second venue's watermark sits 18 over its
    /// last read. While it is silent a real 18 loss on the first venue goes unbooked: the claims exceed
    /// the real holdings by the whole gap and by no more. The next mark after the venue answers books it
    function test_PoC_overMarkedSilentVenueHidesALossUpToItsGap() public {
        _netTheTwoMoves(POC_GAIN, POC_LOSS);
        assertEq(_gap(), 0, "the claims equal the real holdings before the silence");
        uint256 aUBefore = meta.aU();
        uint256 navBefore = meta.nav();
        uint256 navLBefore = meta.navL();
        uint256 lastRead = venues[1].valuationInUSDC();

        venues[1].setUnreadable(true);
        keeper.markYield();
        _passTheFreezeWindow();
        assertEq(aycFrozenHeldOf(meta), 0, "the price doors are open again");
        venues[0].lose(POC_LOSS);
        keeper.markYield();

        int256 bound = _watermarkMinusRead(1, lastRead);
        assertGt(bound, 0, "the silent venue sits over its last read");
        assertGt(_gap(), 0, "a real loss is unbooked");
        assertLe(_gap(), bound, "the unbooked loss stays within the watermark gap");
        assertEq(_gap(), bound, "the bound is tight in this state");
        (,, bool lossMarked) = meta.vaultLiquidity();
        assertTrue(lossMarked, "the vault sees no unbooked loss");
        assertEq(meta.aU(), aUBefore, "the float does not move");
        assertEq(meta.nav(), navBefore, "nav() still counts the loss");
        assertEq(meta.navL(), navLBefore, "navL() still counts the loss");

        venues[1].setUnreadable(false);
        keeper.markYield();
        assertEq(_gap(), 0, "the loss is booked once the venue answers");
        assertEq(navBefore - meta.nav(), POC_LOSS * USDC_TO_WAD, "nav() falls by the real loss");
        assertEq(navLBefore - meta.navL(), POC_LOSS, "navL() falls by the real loss");
    }

    /// @notice The second PoC, as a regression on the bound. The first venue's watermark sits under
    /// its last read. While it is silent the mark books the second venue's covered drop against the
    /// float, so the claims fall below the real holdings by the gap and by no more. The drop goes back
    /// into escrow when the venue answers, and the NAV returns
    function test_PoC_underMarkedSilentVenueBooksADropUpToItsGapAndTheNavReturns() public {
        _netTheTwoMoves(POC_GAIN, POC_LOSS);
        uint256 holdings = _realHoldings();
        uint256 aUBefore = meta.aU();
        uint256 sUBefore = meta.currency(id).sU;
        uint256 navBefore = meta.nav();
        uint256 navLBefore = meta.navL();
        int256 bound = _watermarkMinusRead(0, venues[0].valuationInUSDC());
        assertLt(bound, 0, "the silent venue sits under its last read");
        uint256 underBy = uint256(-bound);

        venues[0].setUnreadable(true);
        keeper.markYield(); // books the second venue's covered drop against the float
        _passTheFreezeWindow();
        keeper.markYield();

        assertEq(_realHoldings(), holdings, "no real value moved");
        assertGe(_gap(), bound, "the claims fall below the holdings by no more than the gap");
        assertEq(_gap(), bound, "the bound is tight in this state");
        assertEq(aUBefore - meta.aU(), underBy, "the float took the covered drop");
        assertEq(navLBefore - meta.navL(), underBy, "navL() reads low by the gap");
        assertLe(navBefore - meta.nav(), underBy * USDC_TO_WAD, "nav() reads low by no more than the gap");

        venues[0].setUnreadable(false);
        keeper.markYield();
        assertEq(meta.currency(id).sU - sUBefore, underBy, "the drop is booked back into escrow");
        assertEq(aUBefore - meta.aU(), underBy, "the float does not get it back");
        assertEq(meta.navL(), navLBefore, "navL() returns");
        assertEq(meta.nav(), navBefore, "nav() returns");
    }
}
