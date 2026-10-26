// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

/// @notice Interface for the entries of the single-venue design that the core keeps only to refuse
interface IDeprecated {
    /// @notice Deprecated: the single-venue design is closed. Always reverts. Use listAdapter
    function setAdapter(address) external;

    /// @notice Deprecated: implicit venue selection is closed. Always reverts. Use deployIdle(address,uint256)
    function deployIdle(uint256) external;
}
