// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

/// @notice Exposes the original caller while a callback-based plan is executing.
/// @dev Descends from v4-periphery's `IMsgSender.sol`. ViFi records the caller
/// in a transient slot per entry and returns zero outside an active plan or
/// quote; upstream leaves the storage mechanism to the implementer.
interface IMsgSender {
    /**
     * @notice Returns the caller recorded at the current router entry.
     * @dev Meaningful only while an `execute` or quote plan is in progress. The router clears
     *      the transient value before a successful outer call returns.
     * @return The original external caller, or address(0) outside an active plan.
     */
    function msgSender() external view returns (address);
}
