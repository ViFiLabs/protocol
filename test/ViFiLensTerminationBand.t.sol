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
