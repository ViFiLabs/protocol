// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

/// @notice Interface for the payout escrow of an ssAMM hook: a leg the token refuses to pay out stays with the
/// pool, outside the reserves, until its owner claims it
/// @dev Both legs are held in the pool's currency order. An exit pays each leg on its own, so a leg that
/// reverts leaves the other leg paid and the exit settled; the unpaid leg is recorded here for the owner.
/// Escrowed amounts are never counted in the reserves, in the pool's invariant or in any share price
interface IssAMMEscrow {
    /// @notice Emitted when an exit could not pay one or both legs and holds them for the owner
    /// @param owner The Guarantor the legs belong to
    /// @param amount0 The currency0 leg held back, in the token's own decimals
    /// @param amount1 The currency1 leg held back, in the token's own decimals
    event LegEscrowed(address indexed owner, uint256 amount0, uint256 amount1);

    /// @notice Emitted when an owner's escrowed legs are paid out
    /// @param owner The Guarantor paid
    /// @param amount0 The currency0 leg paid, in the token's own decimals
    /// @param amount1 The currency1 leg paid, in the token's own decimals
    event EscrowClaimed(address indexed owner, uint256 amount0, uint256 amount1);

    /// @notice Pays owner every leg held for them, in full
    /// @dev VifiKeeper only, inside a lock that is already open. Reverts with the token's error when a transfer
    /// is still refused, which leaves the escrow as it was, so a claim can be retried any number of times. It
    /// reverts ssAMM__NothingEscrowed when nothing is held. Unlike an exit, it forwards all the gas it has to
    /// the token, so a caller must give it enough
    /// @param owner The Guarantor, named by VifiKeeper as its own caller
    /// @return amount0 The currency0 leg paid, in the token's own decimals
    /// @return amount1 The currency1 leg paid, in the token's own decimals
    function claimEscrow(address owner) external returns (uint256 amount0, uint256 amount1);

    /// @notice Returns what is held for owner, in the key's currency order
    /// @param owner The Guarantor
    /// @return amount0 The currency0 leg, in the token's own decimals
    /// @return amount1 The currency1 leg, in the token's own decimals
    function escrowOf(address owner) external view returns (uint256 amount0, uint256 amount1);

    /// @notice Returns what is held for every owner together, in the key's currency order
    /// @dev These amounts are claims the pool holds in the PoolManager above its reserves. A sweep leaves them
    /// alone
    /// @return amount0 The currency0 leg, in the token's own decimals
    /// @return amount1 The currency1 leg, in the token's own decimals
    function escrowTotals() external view returns (uint256 amount0, uint256 amount1);
}
