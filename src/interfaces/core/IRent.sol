// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

/// @notice Interface for Guarantor rent
interface IRent {
    /// @notice Emitted when a Guarantor's rent is paid
    /// @param ccy The currency the rent accrued in
    /// @param holder The Guarantor paid
    /// @param usdcOut The amount paid, in USDC 6 dp
    event RentClaimed(bytes32 indexed ccy, address indexed holder, uint256 usdcOut);

    /// @notice Pays holder the rent their position in id has accrued
    /// @dev Permissionless; the payout always goes to holder, not the caller. Once a loss past the Vault's
    /// books and every position has written id's rent down, each Guarantor is paid the same share of its
    /// rent, whatever the order of claims, and the rest of its rent is written off as it claims. When idle
    /// USDC does not cover the payment, the venues pay the rest, and before each venue it asks the call
    /// reverts as a whole if the gas left is below what that venue's capped calls can use
    /// @param id The currency the rent accrued in
    /// @param holder The Guarantor to pay
    /// @return usdcOut The amount paid, in USDC 6 dp
    function claimRent(bytes32 id, address holder) external returns (uint256 usdcOut);

    /// @notice Returns the rent accumulator for id
    /// @param id The currency to read
    /// @return The accumulated rent per share, in WAD dollars scaled by 1e18
    function rentIndex(bytes32 id) external view returns (uint256);
}
