// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

/// @notice Interface for the Owner's collection of the vault's manager fees
interface IManagerFees {
    /// @notice Emitted when the Owner collects the manager fees
    /// @param to The recipient the Owner named, which need not be the caller
    /// @param amount The fees paid out, in USDC 6 dp
    /// @param friction What the AYC venue kept beyond the dollars it delivered, in USDC 6 dp; the Vault bears
    /// it, not the fees. Zero when idle USDC covered the payment
    event ManagerFeeCollected(address indexed to, uint256 amount, uint256 friction);

    /// @notice Pays amount of the booked manager fees to to
    /// @dev Owner only, through governance. Reverts while the core is globally paused. It pays to rather than
    /// the caller because a call relayed through VifiGovernance.execute arrives from the governance contract
    /// itself. If the dollars sit in an AYC venue, the payout withdraws them and the Vault bears the
    /// friction; before each venue it asks, the call reverts as a whole if the gas left is below what that
    /// venue's capped calls can use. The call reverts with FrictionExceedsFloat when the Vault's books cannot
    /// bear the friction, and an amount up to ViFiLens.idleUSDC pulls nothing from a venue. The fees rank behind
    /// the float reserved for redeemers: while a reservation stands, the call reverts when an unbooked loss
    /// leaves the float unable to cover it. Before the venue reads that decide this, it reverts as a whole if
    /// the gas left is below what one read of every venue can use
    /// @param to The recipient, normally the Owner itself. Never zero
    /// @param amount The fees to collect, in USDC 6 dp, at most the booked fees
    function collectManagerFee(address to, uint256 amount) external;
}
