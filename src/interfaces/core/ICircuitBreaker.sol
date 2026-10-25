// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

/// @notice Interface for the Guardian's circuit breaker on the core
interface ICircuitBreaker {
    /// @notice Emitted when the Guardian sets or releases a pause
    /// @dev A release is a PauseSet whose until equals the block timestamp
    /// @param isGlobal True for the whole protocol, false for one currency
    /// @param ccy The currency paused, or zero when isGlobal
    /// @param until The timestamp the scope is live again, exclusive
    event PauseSet(bool isGlobal, bytes32 indexed ccy, uint256 until);

    /// @notice Pauses the whole protocol or one currency for duration seconds
    /// @dev Guardian only. The pause expires on its own; a duration of zero releases it early
    /// @param isGlobal True to pause the whole protocol, false to pause one currency
    /// @param ccy The currency to pause; must be zero when isGlobal, and a registered currency otherwise
    /// @param duration The pause length in seconds, at most pauseMax
    function pause(bool isGlobal, bytes32 ccy, uint256 duration) external;

    /// @notice Returns the longest pause a single call may set
    /// @return The maximum duration, in seconds
    function pauseMax() external view returns (uint256);

    /// @notice Returns when the protocol-wide pause ends
    /// @return The timestamp the protocol is live again; it is paused while block.timestamp is below it
    function pausedUntil() external view returns (uint256);

    /// @notice Returns when the pause on id ends
    /// @param id The currency
    /// @return The timestamp the currency is live again; it is paused while block.timestamp is below it
    function pausedUntilOf(bytes32 id) external view returns (uint256);
}
