// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

/// @notice Raw reads of the core's storage, for values the core keeps without a getter of its own
/// @dev CoreStateLib turns the words into typed values
interface ICoreState {
    /// @notice Returns the word stored at slot
    /// @dev The layout is append-only across upgrades
    /// @param slot The storage slot
    /// @return value The raw word
    function extsload(bytes32 slot) external view returns (bytes32 value);
}
