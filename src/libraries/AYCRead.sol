// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IAYCAdapter} from "src/interfaces/IAYCAdapter.sol";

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
///                a cap alone does not bound what the callee receives when the
///                caller runs lean - but only the caller knows how many reads
///                its loop still owes, so the floor that keeps a starved read
///                from masquerading as a broken adapter is the loop's one
///                aggregate precondition (`Airlock._recognizedAssets`), not a
///                per-read check here. Gas is the caller's own to supply, so
///                nobody else can starve it.
///   isolation    a revert returns `(false, 0)` rather than bubbling, leaving
///                the caller to decide. I7's decision is the caller's; this
///                library only refuses to make one adapter's failure fatal,
///                and it never reverts on its own account.
library AYCRead {
    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     Constant Variables                     */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The gas an adapter's read may spend. A conforming adapter costs a
    /// couple of cold external calls; this is an order above that, so it bounds
    /// the pathological case without constraining an honest implementation.
    /// Callers that loop over the adapter set hold `len` reads' worth of gas
    /// before the first one, priced off this constant (see the header).
    uint256 internal constant READ_GAS_LIMIT = 200_000;

    /// @dev The ceiling on a decoded valuation, 6d: 1e24 dollars, far past any
    /// real custody. The boundary contains the return VALUE, not only the
    /// call - an unbounded number would panic checked arithmetic in the
    /// caller's frame, past the boundary, inside the loop every mark runs.
    /// Chosen so every downstream step stays deep inside uint256: the BPS
    /// haircut multiplies by 1e4 and the ledger crossing by 1e12, peaking a
    /// reportable value at 1e46 against 2^256 ~ 1.16e77.
    uint256 internal constant MAX_REPORTABLE = 1e30;

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      Valuation read                        */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice Reads an adapter's valuation without letting it stall the caller.
    /// @dev Returns `ok = false` for every failure mode, and never reverts: a
    ///      revert, running out of the capped gas, a return too short to decode,
    ///      an address with no code, or a value past `MAX_REPORTABLE` - a
    ///      number no real custody reaches, reported only by a bug or a
    ///      compromise, and unreadable is what a caller can survive where a
    ///      panic in its own frame is not. A read starved by the caller's own
    ///      gas lands in the same `(false, 0)` - distinguishing it is the
    ///      caller's job, done once per loop rather than once per read (see
    ///      the header).
    /// @param adapter The admitted adapter to read.
    /// @return ok Whether the adapter answered.
    /// @return usdcValue The value it reported, 6d, or zero when `ok` is false.
    function valuationOf(address adapter) internal view returns (bool ok, uint256 usdcValue) {
        // Low-level and static on purpose: see the header. A typed call would
        // bubble the adapter's revert and take the whole close with it.
        (bool success, bytes memory ret) =
            adapter.staticcall{gas: READ_GAS_LIMIT}(abi.encodeCall(IAYCAdapter.valuationInUSDC, ()));

        // `staticcall` to a codeless address succeeds with empty returndata, so
        // the length check is what distinguishes an answer from an absence.
        if (!success || ret.length < 32) return (false, 0);

        uint256 reported = abi.decode(ret, (uint256));
        if (reported > MAX_REPORTABLE) return (false, 0);
        return (true, reported);
    }
}
