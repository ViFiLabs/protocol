// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IAYCAdapter} from "src/interfaces/IAYCAdapter.sol";
import {Errors} from "src/utils/Errors.sol";

/// @notice The containment boundary the core reads an admitted adapter through.
/// @dev I7 sums one external call per admitted adapter at every lock close
/// (tech-spec 3.8), which makes an adapter the only untrusted code on every
/// mutation path in the protocol. The spec names the two hazards that follow:
/// "a single heavy or reverting adapter stalls every mutation through I7, and
/// the per-adapter calls are a reentrancy surface". This library closes both at
/// the call site rather than trusting admission to have excluded them.
///
/// Three properties, in the order they matter:
///
///   reentrancy   `staticcall` cannot mutate, so an adapter cannot re-enter the
///                core mid-close however it is written. This is why the read is
///                a low-level call and not `IAYCAdapter(a).valuationInUSDC()` -
///                the `view` in the interface is the adapter's promise, and a
///                promise is not a guarantee.
///   liveness     the call is gas-capped, so an adapter that burns gas fails
///                its own read instead of the transaction. The 63/64 rule means
///                a cap alone does not bound what the callee receives, so the
///                caller's remaining gas is checked first - otherwise a
///                griefer could enter with just enough gas to starve the read
///                and turn a lie into a revert.
///   isolation    a revert returns `(false, 0)` rather than bubbling, leaving
///                the caller to decide. I7's decision is the caller's; this
///                library only refuses to make one adapter's failure fatal.
library AYCRead {
    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     Constant Variables                     */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The gas an adapter's read may spend. A conforming adapter costs a
    /// couple of cold external calls; this is an order above that, so it bounds
    /// the pathological case without constraining an honest implementation.
    uint256 internal constant READ_GAS_LIMIT = 200_000;

    /// @dev The 63/64 rule (EIP-150) means a callee receives at most 63/64 of
    /// what the caller holds, so the cap binds only above this floor. Below it
    /// the read would fail for lack of gas rather than for cause, and an honest
    /// adapter would be indistinguishable from a broken one.
    uint256 internal constant MIN_GAS_TO_READ = READ_GAS_LIMIT * 64 / 63 + 5_000;

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      Valuation read                        */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice Reads an adapter's valuation without letting it stall the caller.
    /// @dev Returns `ok = false` for every failure mode an adapter controls: a
    ///      revert, running out of the capped gas, a return too short to decode,
    ///      or an address with no code. It reverts only for the one failure the
    ///      adapter does not control - the caller arriving with too little gas
    ///      to give the read a fair attempt - because silently reporting zero
    ///      there would understate custody and could fail I7 spuriously.
    /// @param adapter The admitted adapter to read.
    /// @return ok Whether the adapter answered.
    /// @return usdcValue The value it reported, 6d, or zero when `ok` is false.
    function valuationOf(address adapter) internal view returns (bool ok, uint256 usdcValue) {
        require(gasleft() >= MIN_GAS_TO_READ, Errors.AYC__InsufficientGasForRead());

        // Low-level and static on purpose: see the header. A typed call would
        // bubble the adapter's revert and take the whole close with it.
        (bool success, bytes memory ret) =
            adapter.staticcall{gas: READ_GAS_LIMIT}(abi.encodeCall(IAYCAdapter.valuationInUSDC, ()));

        // `staticcall` to a codeless address succeeds with empty returndata, so
        // the length check is what distinguishes an answer from an absence.
        if (!success || ret.length < 32) return (false, 0);

        return (true, abi.decode(ret, (uint256)));
    }
}
