// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

/// @notice The ERC-7540 interfaces vifiUSDC implements, declared here because the standard is not vendored
/// @dev Functions only: events do not change an ERC-165 interface id, and RedeemRequest and OperatorSet are
/// declared in IVifiUSDC. Interface ids are computed from these signatures, never hardcoded, so a published
/// id cannot drift from the functions behind it

/// @notice ERC-7540's operator model: a controller may authorize another account to act on its requests and
/// claims
interface IERC7540Operator {
    /// @notice Grants or revokes operator's authority over the caller's requests and claims
    /// @dev Reverts while the protocol is paused
    /// @param operator The account to authorize; cannot be the caller
    /// @param approved True to grant, false to revoke
    /// @return success True on success
    function setOperator(address operator, bool approved) external returns (bool);
    /// @notice Returns whether operator may act for controller
    /// @param controller The claim owner
    /// @param operator The account to check
    /// @return status True if approved
    function isOperator(address controller, address operator) external view returns (bool status);
}

/// @notice ERC-7540's asynchronous redemption functions
/// @dev redeem and withdraw keep their ERC-4626 selectors and are claimed under that interface's id, as the
/// standard arranges
interface IERC7540Redeem {
    /// @notice Escrows owner's shares into the open epoch's redemption batch; the price is set later, at
    /// fulfilment
    /// @dev Caller must be owner or an operator of owner; an ERC-20 allowance is not enough. The controller
    /// receives the claim. The escrowed shares stay in supply and move with the NAV until the epoch is priced,
    /// and the payout is not guaranteed to be above zero. Reverts while paused or for zero shares.
    /// @param shares The shares to escrow, 18 dp
    /// @param controller The account that receives the claim. Must be nonzero and different from the vault.
    /// @param owner The account whose shares are escrowed
    /// @return requestId The epoch joined, never zero; every request in one epoch shares it
    function requestRedeem(uint256 shares, address controller, address owner) external returns (uint256 requestId);

    /// @notice Returns the controller's shares in an epoch that are not yet claimable
    /// @dev Includes funded shares while claims are suspended because the float cannot cover the vault's
    /// reservations. Zero for a request too small to pay out
    /// @param requestId The epoch; an invalid id returns zero
    /// @param controller The claim owner
    /// @return pendingShares The shares, 18 dp
    function pendingRedeemRequest(uint256 requestId, address controller) external view returns (uint256 pendingShares);

    /// @notice Returns the controller's shares in an epoch that can be claimed now
    /// @dev A priced epoch's price and obligation never change; a loss can suspend claims until the float
    /// covers the vault's reservations again
    /// @param requestId The epoch; an invalid id returns zero
    /// @param controller The claim owner
    /// @return claimableShares The shares, 18 dp
    function claimableRedeemRequest(uint256 requestId, address controller)
        external
        view
        returns (uint256 claimableShares);
}
