// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

/// @notice A source of O_R, the naira rate the core splits against.
interface IRateSource {
    /// @notice O_R, NGN per USD, WAD.
    function rate() external view returns (uint256);
}
