// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IBaseAYCAdapter} from "src/interfaces/IBaseAYCAdapter.sol";
import {GasScriptedVenue} from "test/utils/GasScriptedVenue.sol";
import {SilentVenueWriteDownBase, IKeeperWriteDown} from "test/SilentVenueWriteDown.t.sol";
import {Addresses} from "src/utils/Addresses.sol";

/// @notice What a written-down venue books back when it answers again, through the real keeper and core
contract SilentVenueRecoveryTest is SilentVenueWriteDownBase {
    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                   Recovery book-back                       */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function _answerAgain() internal {
        venue.script(IBaseAYCAdapter.valuationInUSDC.selector, GasScriptedVenue.Mode.Honest, 0);
    }

    /// @dev A venue written down and then answering again books what it recovers at the next mark, up to the
    /// written-down amount, and the amount falls by what was booked. The book-back lands in the currencies' escrow,
    /// as every gain does, and not in the float that took the loss
    function test_recovery_booksTheWrittenDownAmountBackAtTheNextTrustedMark() public {
        _fixtureWithEveryStageFunded();
        uint256 loss = _claim().float / 2;
        _writeDownBy(loss);
        uint256 floatAfter = meta.aU();
        uint256 watermark = meta.aycMarked(address(venue));

        _answerAgain();
        uint256 y = keeper.markYield();

        assertApproxEqAbs(y, loss, 1, "the recovery books at once");
        assertEq(
            IKeeperWriteDown(address(meta)).writtenDown(address(venue)), loss - y, "and the amount falls by what booked"
        );
        assertEq(meta.aycMarked(address(venue)), watermark + y, "the watermark rose by the gain booked");
        assertEq(meta.aU(), floatAfter, "the float is not credited");
        _assertBackingCoversBuckets("after the book-back");
    }

    function test_recovery_aPartialRecoveryLeavesTheRestOutstanding() public {
        _fixtureWithEveryStageFunded();
        uint256 loss = _claim().float / 2;
        uint256 stillLost = loss / 4;
        _writeDownBy(loss);
        venue.lose(stillLost);

        _answerAgain();
        uint256 y = keeper.markYield();

        assertApproxEqAbs(y, loss - stillLost, 1, "only what came back books");
        assertEq(IKeeperWriteDown(address(meta)).writtenDown(address(venue)), loss - y, "the rest stays outstanding");
        assertApproxEqAbs(
            IKeeperWriteDown(address(meta)).writtenDown(address(venue)), stillLost, 1, "and equals what is still lost"
        );
    }

    /// @dev Value above the written-down amount books as a gain by the mark's own rule, and the amount stops at zero
    function test_recovery_valueAboveTheWrittenDownAmountDoesNotMakeItNegative() public {
        _fixtureWithEveryStageFunded();
        uint256 loss = _claim().float / 2;
        uint256 extra = 300e6;
        _writeDownBy(loss);
        fundUSDC(address(venue), IERC20(Addresses.USDC).balanceOf(address(venue)) + extra);

        _answerAgain();
        uint256 y = keeper.markYield();

        assertApproxEqAbs(y, loss + extra, 1, "the mark books the gain as it always did");
        assertLe(
            IKeeperWriteDown(address(meta)).writtenDown(address(venue)),
            1,
            "and the amount is spent, down to the floor's one unit"
        );
        _assertBackingCoversBuckets("after a recovery past the written-down amount");
    }

    /// @dev A venue that never lost anything has nothing outstanding, so a plain gain leaves the amount at zero
    function test_recovery_aPlainGainLeavesNothingOutstanding() public {
        _fixtureWithEveryStageFunded();
        _answerAgain();
        fundUSDC(address(venue), IERC20(Addresses.USDC).balanceOf(address(venue)) + 100e6);

        assertGt(keeper.markYield(), 0);
        assertEq(IKeeperWriteDown(address(meta)).writtenDown(address(venue)), 0);
    }

    /// @dev Written down twice, lower each time, the outstanding amounts add and a recovery spends their sum
    function test_recovery_spendsTheSumOfTwoWriteDowns() public {
        _fixtureWithEveryStageFunded();
        uint256 first = _claim().float / 4;
        uint256 second = first / 2;
        _writeDownBy(first);
        _writeDownBy(second);
        assertEq(IKeeperWriteDown(address(meta)).writtenDown(address(venue)), first + second);

        _answerAgain();
        uint256 y = keeper.markYield();

        assertApproxEqAbs(y, first + second, 1);
        assertEq(IKeeperWriteDown(address(meta)).writtenDown(address(venue)), first + second - y);
    }

    /// @dev Bounded over the loss and what stays lost: the amount outstanding after the recovery is the written-down
    /// amount less what the mark booked, and the books stay covered
    /// forge-config: default.fuzz.runs = 256
    /// forge-config: pr.fuzz.runs = 256
    /// forge-config: ci.fuzz.runs = 256
    function test_fuzz_recovery_theOutstandingAmountFallsByWhatTheMarkBooked(uint256 lossSeed, uint256 stillLostSeed)
        public
    {
        _fixtureWithEveryStageFunded();
        uint256 loss = bound(lossSeed, 1, _claim().float);
        uint256 stillLost = bound(stillLostSeed, 0, loss);
        _writeDownBy(loss);
        venue.lose(stillLost);

        _answerAgain();
        uint256 y = keeper.markYield();

        assertLe(y, loss - stillLost, "no more than came back");
        assertEq(
            IKeeperWriteDown(address(meta)).writtenDown(address(venue)),
            loss - y,
            "the amount fell by exactly what booked"
        );
        _assertBackingCoversBuckets("after the recovery");
    }
}
