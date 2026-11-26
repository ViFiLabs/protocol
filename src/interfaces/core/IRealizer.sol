// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

/// @notice Interface for marking the AYC position and realizing its losses on the core
interface IRealizer {
    /// @notice Emitted when depth is pulled out of the live currencies to cover an AYC loss
    /// @dev Emitted by realizeForLoss, and by markYield when its loss escalates
    /// @param residual The unbooked loss at the call, in USDC 6 dp
    /// @param realized The amount raised from positions and written down, in USDC 6 dp
    /// @param unmet The part of the loss no live currency could cover, in USDC 6 dp
    event Realized(uint256 residual, uint256 realized, uint256 unmet);

    /// @notice Marks the AYC position, crediting any gain to the currencies and absorbing any loss
    /// @dev VifiKeeper only. A loss the ledgers cannot absorb escalates into realizeForLoss, which can
    /// unwind depth and terminate currencies
    /// @return y The gain recognized, in USDC 6 dp
    function markYield() external returns (uint256 y);

    /// @notice Pulls depth out of every live currency, pro rata, until the AYC loss is covered
    /// @dev VifiKeeper only
    /// @return realized The amount raised and written down, in USDC 6 dp
    /// @return unmet The part of the loss no live currency could cover, in USDC 6 dp
    function realizeForLoss() external returns (uint256 realized, uint256 unmet);

    /// @notice Returns what the AYC position at venue was worth at its last mark
    /// @param venue The AYC adapter
    /// @return The value at the last mark, in USDC 6 dp
    function aycMarked(address venue) external view returns (uint256);

    /// @notice Returns the amount realizeForLoss would pull out of id at the current state
    /// @dev Reads the vpAMM position, which a swap moves; not a settlement or termination quote
    /// @param id The currency
    /// @return The amount, in USDC 6 dp
    function realizationShare(bytes32 id) external view returns (uint256);
}
