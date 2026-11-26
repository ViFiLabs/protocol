// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

/// @notice Interface for the entries of the single-venue design that the core keeps only to refuse
interface IDeprecated {
    /// @notice DEPRECATED: singleton admission is closed - use listAdapter instead.
    function setAdapter(address) external;

    /// @notice DEPRECATED: implicit venue selection is closed - use deployIdle(address,uint256) instead.
    function deployIdle(uint256) external;

    /// @notice DEPRECATED: the desk prices off absolute door prices, not a premium over the oracle rate - use setOtcPrices instead.
    function setOtcPremiumLimit(bytes32, uint256) external;
}
