// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {IBaseAYCAdapter} from "src/interfaces/IBaseAYCAdapter.sol";
import {GasScriptedVenue} from "test/utils/GasScriptedVenue.sol";
import {SilentVenueWriteDownBase} from "test/SilentVenueWriteDown.t.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {TEST_GAIN_RATE_BPS} from "test/utils/AycCaps.sol";

/// @notice What a written-down venue that answers again books at the next trusted mark, through the real keeper and
/// core. Nothing records the write-down as owed: the booking is the mark's own gain rule, so a recovery books at the
/// venue's gain rate and the rest of it waits for later marks
contract SilentVenueRecoveryTest is SilentVenueWriteDownBase {
    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                 A venue that answers again                 */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function _answerAgain() internal {
        venue.script(IBaseAYCAdapter.valuationInUSDC.selector, GasScriptedVenue.Mode.Honest, 0);
    }

    uint256 internal constant WEEK = 7 days;

    /// @dev What one mark after a week may book for the venue: its base, the larger of its watermark and principal, at
    /// the listed rate for seven days
    function _weekAllowance() internal view returns (uint256) {
        uint256 base = Math.max(meta.aycMarked(address(venue)), venue.principal());
        return Math.mulDiv(base, TEST_GAIN_RATE_BPS * WEEK, 10_000 * 365 days);
    }

    /// @dev A venue written down and then answering again is a gain like any other at the next trusted mark: it books
    /// what the venue now reads above the lowered watermark, no faster than the venue's gain rate allows. The gain
    /// lands in the currencies' escrow, as every gain does, and not in the float that took the loss
    function test_recovery_aVenueThatAnswersAgainBooksItsGainAtTheNextTrustedMark() public {
        _fixtureWithEveryStageFunded();
        uint256 loss = _claim().float / 2;
        _writeDownBy(loss);
        uint256 floatAfter = meta.aU();
        uint256 watermark = meta.aycMarked(address(venue));

        _answerAgain();
        vm.warp(vm.getBlockTimestamp() + WEEK);
        uint256 allowance = _weekAllowance();
        assertLt(allowance, loss, "not vacuous: the recovery is larger than one week's allowance");
        uint256 y = keeper.markYield();

        assertApproxEqAbs(y, allowance, 2, "one mark books the allowance and no more");
        assertEq(meta.aycMarked(address(venue)), watermark + y, "the watermark rose by the gain booked");
        assertEq(meta.aU(), floatAfter, "the float is not credited");
        _assertBackingCoversBuckets("after the gain");
    }

    function test_recovery_aPartialRecoveryBooksOnlyWhatCameBack() public {
        _fixtureWithEveryStageFunded();
        uint256 loss = _claim().float / 2;
        uint256 stillLost = loss / 4;
        _writeDownBy(loss);
        venue.lose(stillLost);

        _answerAgain();
        vm.warp(vm.getBlockTimestamp() + WEEK);
        uint256 allowance = _weekAllowance();
        assertLt(allowance, loss - stillLost, "not vacuous: what came back is larger than one week's allowance");
        uint256 y = keeper.markYield();

        assertApproxEqAbs(y, allowance, 2, "one mark books the allowance of what came back");
    }

    /// @dev Value above what was written down books as a gain by the mark's own rule
    function test_recovery_valueAboveTheWrittenDownAmountBooksAsAnOrdinaryGain() public {
        _fixtureWithEveryStageFunded();
        uint256 loss = _claim().float / 2;
        uint256 extra = 300e6;
        _writeDownBy(loss);
        fundUSDC(address(venue), IERC20(Addresses.USDC).balanceOf(address(venue)) + extra);

        _answerAgain();
        vm.warp(vm.getBlockTimestamp() + WEEK);
        uint256 allowance = _weekAllowance();
        assertLt(allowance, loss + extra, "not vacuous: the gain is larger than one week's allowance");
        uint256 y = keeper.markYield();

        assertApproxEqAbs(y, allowance, 2, "the mark books the gain at the rate bound, as for any gain");
        _assertBackingCoversBuckets("after a recovery past the written-down amount");
    }

    /// @dev Written down twice, lower each time, a recovery books the sum of the two falls, one allowance a week
    function test_recovery_booksTheSumOfTwoWriteDowns() public {
        _fixtureWithEveryStageFunded();
        uint256 first = _claim().float / 4;
        uint256 second = first / 2;
        _writeDownBy(first);
        _writeDownBy(second);
        uint256 watermark = meta.aycMarked(address(venue));
        uint256 target = watermark + first + second;

        _answerAgain();
        uint256 booked;
        for (uint256 week = 0; week < 200 && booked + 2 < first + second; week++) {
            vm.warp(vm.getBlockTimestamp() + WEEK);
            uint256 allowance = _weekAllowance();
            uint256 y = keeper.markYield();
            assertLe(y, allowance + 2, "no week books past its allowance");
            booked += y;
        }

        assertApproxEqAbs(booked, first + second, 2, "the weekly marks book the sum of the two falls in full");
        assertApproxEqAbs(meta.aycMarked(address(venue)), target, 2, "the watermark is back where it was");
        _assertBackingCoversBuckets("after the full recovery");
    }

    /// @dev Marks made in the same block as the write-down's recovery book nothing: the allowance needs time
    function test_recovery_aMarkWithNoTimeElapsedBooksNothing() public {
        _fixtureWithEveryStageFunded();
        _writeDownBy(_claim().float / 2);
        _answerAgain();
        keeper.markYield();
        uint256 watermark = meta.aycMarked(address(venue));

        assertEq(keeper.markYield(), 0, "a second mark in the same block books nothing");
        assertEq(meta.aycMarked(address(venue)), watermark, "and the watermark holds");
    }

    /// @dev Bounded over the loss and what stays lost: the mark books no more than came back, and the books stay
    /// covered
    /// @dev Unoptimized, 256 runs took 13.7 seconds, so the default profile is capped at 64.
    /// forge-config: default.fuzz.runs = 64
    /// forge-config: pr.fuzz.runs = 256
    /// forge-config: ci.fuzz.runs = 256
    function test_fuzz_recovery_theMarkBooksNoMoreThanCameBack(uint256 lossSeed, uint256 stillLostSeed) public {
        _fixtureWithEveryStageFunded();
        uint256 loss = bound(lossSeed, 1, _claim().float);
        uint256 stillLost = bound(stillLostSeed, 0, loss);
        _writeDownBy(loss);
        venue.lose(stillLost);

        _answerAgain();
        vm.warp(vm.getBlockTimestamp() + WEEK);
        uint256 allowance = _weekAllowance();
        uint256 y = keeper.markYield();

        assertLe(y, loss - stillLost, "no more than came back");
        assertLe(y, allowance + 2, "and no more than the rate allows");
        _assertBackingCoversBuckets("after the recovery");
    }
}
