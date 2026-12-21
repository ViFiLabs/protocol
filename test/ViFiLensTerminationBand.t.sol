// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {TerminateAtRefusalFixture} from "test/TerminateAt.t.sol";
import {Errors} from "src/utils/Errors.sol";
import {PULL_ROUNDINGS_PER_CURRENCY} from "src/MetaVifi.sol";

/// @notice `ViFiLens.terminationBand` against the refusals of `terminateAt`: each flag is up exactly when the door
/// refuses at every rate, so the Curator reads it before signing a rate.
/// @dev The fixture is the one the refusal tests use: a loss and a silent venue are placed the same way, and the
/// door's answer is read next to the lens's.
contract ViFiLensTerminationBandTest is TerminateAtRefusalFixture {
    // One day past the 21 days of price age the fixture's venue admits
    uint256 internal constant PAST_MAX_AGE = 22 days;
    // A loss past the claim, below the float reserved for the struck epoch, USDC 6 dp
    uint256 internal constant LOSS_PAST_CLAIM = 5_000e6;
    // The scale from USDC to redemption-token units
    uint256 internal constant USDC_TO_WAD_T = 1e12;

    function _flags() internal view returns (bool lossPending, bool venueSilent) {
        (,,, lossPending, venueSilent) = lens.terminationBand(id);
    }

    function test_terminationBand_flagsALossWithFloatReservedForAStruckEpoch() public {
        (bool pending0, bool silent0) = _flags();
        assertFalse(pending0, "no loss yet");
        assertFalse(silent0, "every venue answers");

        _reserve();
        assertGt(meta.aResU(), 0, "float is reserved");
        _pendLoss();
        (bool pending1, bool silent1) = _flags();
        assertTrue(pending1, "the loss past the claim, without the reserved float, is a loss");
        assertFalse(silent1, "every venue answers");

        _ready();
        (uint256 lo,) = _band();
        vm.prank(curator);
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__TerminateAtLossStands.selector, _doorPast()));
        keeper.terminateAt(id, lo);
    }

    function test_terminationBand_flagsALossOnlyPastTheRoundingAllowance() public {
        uint256 tol = PULL_ROUNDINGS_PER_CURRENCY * meta.currencyCount();
        _impairPast(tol);
        (bool atAllowance,) = _flags();
        assertFalse(atAllowance, "a loss within the allowance is dust");
        _impairPast(tol + 1);
        (bool pastAllowance,) = _flags();
        assertTrue(pastAllowance, "one unit past the allowance is a loss");
    }

    function test_terminationBand_flagsAVenueHoldingValueThatDoesNotAnswer() public {
        vm.mockCallRevert(address(adapter), abi.encodeWithSelector(adapter.valuationInUSDC.selector), "");
        (bool pending, bool silent) = _flags();
        assertFalse(pending, "the silence shows no loss");
        assertTrue(silent, "the venue holds value and does not answer");

        _ready();
        (uint256 lo,) = _band();
        vm.prank(curator);
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__TerminateAtVenueSilent.selector, address(adapter)));
        keeper.terminateAt(id, lo);
    }

    /// @dev A venue whose price is older than the age it was listed for counts as silent, as the door counts it
    function test_terminationBand_flagsAVenueWithAStalePrice() public {
        vm.mockCall(
            address(adapter),
            abi.encodeWithSelector(adapter.priceUpdatedAt.selector),
            abi.encode(block.timestamp - PAST_MAX_AGE)
        );
        (bool pending, bool silent) = _flags();
        assertFalse(pending, "no loss shows");
        assertTrue(silent, "the stale venue is silent");

        _ready();
        (uint256 lo,) = _band();
        vm.prank(curator);
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__TerminateAtVenueSilent.selector, address(adapter)));
        keeper.terminateAt(id, lo);
    }

    /// @dev With float reserved for a struck epoch the view asks each currency for what the raise asks of it. The
    /// loss is below the reserved float, so a view that counted the reservation in the claim would find no loss.
    /// The sweep of the rounding dust goes to the first currency registered, as in the raise
    function test_realizationShare_isTheRaisesDemandWhileFloatIsReserved() public {
        _reserve();
        assertGt(meta.aResU(), LOSS_PAST_CLAIM, "the reservation is larger than the loss");
        _impairPast(LOSS_PAST_CLAIM);

        uint256 shareFirst = lens.realizationShare(id);
        uint256 shareSecond = lens.realizationShare(second);
        assertGt(shareFirst, 0, "the first currency is asked for something");
        assertGt(shareSecond, 0, "and so is the second");
        uint256 sweep = LOSS_PAST_CLAIM - shareFirst - shareSecond;
        assertLt(sweep, 3, "what the shares leave is rounding dust");

        uint256 supplyFirst = meta.currency(id).rt.totalSupply();
        uint256 supplySecond = meta.currency(second).rt.totalSupply();
        (uint256 realized, uint256 unmet) = keeper.realizeForLoss();

        assertEq(realized, LOSS_PAST_CLAIM, "the raise places the loss");
        assertEq(unmet, 0, "with nothing left over");
        assertEq((supplySecond - meta.currency(second).rt.totalSupply()) / USDC_TO_WAD_T, shareSecond, "second share");
        assertEq(
            (supplyFirst - meta.currency(id).rt.totalSupply()) / USDC_TO_WAD_T, shareFirst + sweep, "first share + dust"
        );
    }

    function test_terminationBand_clearsOnceTheLossIsGone() public {
        _pendLoss();
        (bool pending0,) = _flags();
        assertTrue(pending0, "a loss stands");

        vm.clearMockedCalls();
        keeper.markYield();
        (bool pending1, bool silent1) = _flags();
        assertFalse(pending1, "the loss is gone");
        assertFalse(silent1, "every venue answers");

        _ready();
        (uint256 lo,) = _band();
        vm.prank(curator);
        keeper.terminateAt(id, lo);
        assertTrue(meta.currency(id).terminated, "the door agrees with the lens");
    }
}
