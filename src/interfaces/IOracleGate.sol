// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

/// @notice Boundary for a currency's oracle acceptance gate.
/// @dev Only ViFiCore calls a configured gate. The gate owns source validity;
/// Core owns the copied accepted rate, acceptance time, and stale threshold.
interface IOracleGate {
    /// @notice Why a proposed oracle print was not accepted.
    /// @dev Append-only: ordinal values are part of the gate ABI.
    enum RejectReason {
        NONE,
        NO_PRINT,
        ALREADY_ACCEPTED,
        STALE_PUBLICATION,
        DEVIATION,
        MOVE_BUDGET,
        READ_FAILURE
    }

    /**
     * @notice Polls the gate source and attempts to accept one new print.
     * @dev A rejected print is a normal hold-last result and never reverts.
     *      `newRate` is source-controlled until `accepted` is true, so it is
     *      unsafe to use directly as a settlement price.
     * @return accepted True only when the gate accepted and anchored `newRate`.
     * @return newRate The accepted 1e18-scaled rate, meaningful only if accepted.
     * @return reason `NONE` on acceptance, otherwise the rejection reason.
     */
    function poke() external returns (bool accepted, uint256 newRate, RejectReason reason);
}
