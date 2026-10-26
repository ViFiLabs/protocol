// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

/// @notice Interface for the core's protocol-wide dollar ledgers
interface ILedgers {
    /// @notice Returns the float: the undeployed dollars not committed to any currency
    /// @return The float, in USDC 6 dp
    function aU() external view returns (uint256);

    /// @notice Returns the part of the float reserved for redemption claims the vault has already published
    /// @dev Only a vault collection may draw it down. Other float uses queue behind it
    /// @return The reserve, in USDC 6 dp
    function aResU() external view returns (uint256);

    /// @notice Returns the booked manager fees that the Owner has not yet collected
    /// @return The fees, in USDC 6 dp
    function tU() external view returns (uint256);
}
