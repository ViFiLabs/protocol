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
    /// @dev Permissionless; the payout always goes to holder, not the caller. When idle USDC does not cover
    /// the payment, the venues pay the rest, and the call reverts as a whole, before it pulls from any venue,
    /// if the gas left is below what every venue call of the payment can use
    /// @param id The currency the rent accrued in
    /// @param holder The Guarantor to pay
    /// @return usdcOut The amount paid, in USDC 6 dp
    function claimRent(bytes32 id, address holder) external returns (uint256 usdcOut);

    /// @notice Returns the rent accumulator for id
    /// @param id The currency to read
    /// @return The accumulated rent per share, in WAD dollars scaled by 1e18
    function rentIndex(bytes32 id) external view returns (uint256);
}
