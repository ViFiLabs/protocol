// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IBaseAYCAdapter} from "src/interfaces/IBaseAYCAdapter.sol";
import {GasScriptedVenue} from "test/utils/GasScriptedVenue.sol";
import {SilentVenueWriteDownBase} from "test/SilentVenueWriteDown.t.sol";
import {Addresses} from "script/helpers/Addresses.sol";

/// @notice What a written-down venue that answers again books at the next trusted mark, through the real keeper and
/// core. Nothing records the write-down as owed: the booking is the mark's own gain rule
contract SilentVenueRecoveryTest is SilentVenueWriteDownBase {
    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                 A venue that answers again                 */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function _answerAgain() internal {
        venue.script(IBaseAYCAdapter.valuationInUSDC.selector, GasScriptedVenue.Mode.Honest, 0);
    }

    /// @dev A venue written down and then answering again is a gain like any other at the next trusted mark: it books
    /// what the venue now reads above the lowered watermark. The gain lands in the currencies' escrow, as every gain
    /// does, and not in the float that took the loss
    function test_recovery_aVenueThatAnswersAgainBooksItsGainAtTheNextTrustedMark() public {
        _fixtureWithEveryStageFunded();
        uint256 loss = _claim().float / 2;
        _writeDownBy(loss);
        uint256 floatAfter = meta.aU();
        uint256 watermark = meta.aycMarked(address(venue));

        _answerAgain();
        uint256 y = keeper.markYield();

        assertApproxEqAbs(y, loss, 1, "the gain books at once");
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
        uint256 y = keeper.markYield();

        assertApproxEqAbs(y, loss - stillLost, 1, "only what came back books");
    }

    /// @dev Value above what was written down books as a gain by the mark's own rule
    function test_recovery_valueAboveTheWrittenDownAmountBooksAsAnOrdinaryGain() public {
        _fixtureWithEveryStageFunded();
        uint256 loss = _claim().float / 2;
        uint256 extra = 300e6;
        _writeDownBy(loss);
        fundUSDC(address(venue), IERC20(Addresses.USDC).balanceOf(address(venue)) + extra);

        _answerAgain();
        uint256 y = keeper.markYield();

        assertApproxEqAbs(y, loss + extra, 1, "the mark books the gain as it always did");
        _assertBackingCoversBuckets("after a recovery past the written-down amount");
    }

    /// @dev Written down twice, lower each time, a recovery books the sum of the two falls
    function test_recovery_booksTheSumOfTwoWriteDowns() public {
        _fixtureWithEveryStageFunded();
        uint256 first = _claim().float / 4;
        uint256 second = first / 2;
        _writeDownBy(first);
        _writeDownBy(second);

        _answerAgain();
        uint256 y = keeper.markYield();

        assertApproxEqAbs(y, first + second, 1);
    }

    /// @dev Bounded over the loss and what stays lost: the mark books no more than came back, and the books stay
    /// covered
    /// forge-config: default.fuzz.runs = 256
    /// forge-config: pr.fuzz.runs = 256
    /// forge-config: ci.fuzz.runs = 256
    function test_fuzz_recovery_theMarkBooksNoMoreThanCameBack(uint256 lossSeed, uint256 stillLostSeed) public {
        _fixtureWithEveryStageFunded();
        uint256 loss = bound(lossSeed, 1, _claim().float);
        uint256 stillLost = bound(stillLostSeed, 0, loss);
        _writeDownBy(loss);
        venue.lose(stillLost);

        _answerAgain();
        uint256 y = keeper.markYield();

        assertLe(y, loss - stillLost, "no more than came back");
        _assertBackingCoversBuckets("after the recovery");
    }
}
