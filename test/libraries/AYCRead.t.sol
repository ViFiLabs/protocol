// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {AYCRead} from "src/libraries/AYCRead.sol";
import {Errors} from "src/utils/Errors.sol";
import {
    GasHeavyAdapter,
    HonestAdapter,
    MutatingAdapter,
    ReentrantAdapter,
    RevertingAdapter,
    ShortReturnAdapter,
    SilentlyRevertingAdapter
} from "test/utils/AYCMocks.sol";

/// @notice The containment claims, one test per way an adapter can misbehave.
/// @dev I7 puts an untrusted external call on every mutation path, so what is
/// measured here is that no adapter behaviour can take the caller down with it.
contract AYCReadTest is Test {
    /// @dev Exposed so `expectRevert` and gas caps apply to a real call frame.
    function readExternal(address adapter) external view returns (bool, uint256) {
        return AYCRead.valuationOf(adapter);
    }

    function test_valuationOf_honestAdapterAnswers() public {
        (bool ok, uint256 value) = this.readExternal(address(new HonestAdapter(1_234e6)));

        assertTrue(ok, "the honest read failed");
        assertEq(value, 1_234e6, "and reported the wrong number");
    }

    function test_valuationOf_zeroIsAnAnswerNotAFailure() public {
        (bool ok, uint256 value) = this.readExternal(address(new HonestAdapter(0)));

        assertTrue(ok, "a legitimately empty position read as a failure");
        assertEq(value, 0);
    }

    /// @dev The failure the whole boundary exists for: a revert here would
    /// otherwise bubble through I7 and take the lock close with it.
    function test_valuationOf_revertIsContained() public {
        (bool ok, uint256 value) = this.readExternal(address(new RevertingAdapter()));

        assertFalse(ok, "the revert escaped");
        assertEq(value, 0);
    }

    function test_valuationOf_reasonlessRevertIsContained() public {
        (bool ok,) = this.readExternal(address(new SilentlyRevertingAdapter()));

        assertFalse(ok, "the bare revert escaped");
    }

    /// @dev An unbounded loop fails its own read and leaves the caller enough
    /// gas to carry on, which is what "cannot stall every mutation" means.
    function test_valuationOf_gasHeavyAdapterCannotStallTheCaller() public {
        address heavy = address(new GasHeavyAdapter());

        uint256 before = gasleft();
        (bool ok,) = this.readExternal(heavy);
        uint256 spent = before - gasleft();

        assertFalse(ok, "the heavy adapter answered");
        assertLt(spent, AYCRead.READ_GAS_LIMIT * 2, "it spent past its cap");
    }

    /// @dev A codeless address `staticcall`s successfully with empty returndata,
    /// so the length check is the only thing distinguishing it from an answer.
    function test_valuationOf_codelessAddressIsNotAnAnswer() public {
        (bool ok, uint256 value) = this.readExternal(address(0xDEAD));

        assertFalse(ok, "an address with no code answered");
        assertEq(value, 0);
    }

    /// @dev Short returndata would decode past the end of the buffer.
    function test_valuationOf_shortReturnIsRejected() public {
        (bool ok,) = this.readExternal(address(new ShortReturnAdapter()));

        assertFalse(ok, "a truncated return decoded");
    }

    /// @dev The interface says `view`; this adapter does not honour it. Under
    /// `staticcall` its write fails, so the promise is enforced rather than
    /// trusted - which is why the boundary is a low-level call.
    function test_valuationOf_mutatingAdapterCannotWrite() public {
        MutatingAdapter mutator = new MutatingAdapter();

        (bool ok,) = this.readExternal(address(mutator));

        assertFalse(ok, "the mutating read succeeded");
        assertEq(mutator.touched(), 0, "it wrote during a read");
    }

    /// @dev The reentrancy surface the spec names, closed structurally: every
    /// frame beneath a `staticcall` is static too, so the re-entry cannot write
    /// however deep it goes. Note what is NOT asserted - the adapter may still
    /// answer, because it is free to catch its own failed re-entry and return a
    /// number, as this one does. Containment is about what an adapter can do to
    /// the protocol, not about whether it tells the truth; lying is bounded by
    /// the haircut and cap instead.
    function test_valuationOf_reentrantAdapterCannotMutateItsCaller() public {
        MutatingAdapter victim = new MutatingAdapter();
        ReentrantAdapter attacker = new ReentrantAdapter();
        attacker.arm(address(victim), abi.encodeCall(MutatingAdapter.valuationInUSDC, ()));

        this.readExternal(address(attacker));

        assertEq(victim.touched(), 0, "the re-entry mutated state");
    }

    /// @dev A starved read is indistinguishable from an honest zero, and
    /// reporting zero would understate custody in the bound that sums it. The
    /// caller's shortfall is the one failure that is not the adapter's, so it
    /// is the one that reverts.
    function test_valuationOf_revertsWhenTheCallerCannotFundTheRead() public {
        address honest = address(new HonestAdapter(1e6));

        vm.expectRevert(Errors.AYC__InsufficientGasForRead.selector);
        this.readExternal{gas: AYCRead.MIN_GAS_TO_READ - 20_000}(honest);
    }

    function test_valuationOf_gas() public {
        address honest = address(new HonestAdapter(1_234e6));
        this.readExternal(honest);
        vm.snapshotGasLastCall("AYCRead.valuationOf (honest adapter)");
    }
}
