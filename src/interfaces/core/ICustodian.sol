// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

/// @notice Interface for the core as custodian of the vifiUSDC vault's float
interface ICustodian {
    /// @notice Emitted when the Owner collects the manager fees
    /// @param to The recipient the Owner named, which need not be the caller
    /// @param amount The fees paid out, in USDC 6 dp
    /// @param friction What the AYC venue kept beyond the dollars it delivered, in USDC 6 dp; the float bears
    /// it, not the fees. Zero when idle USDC covered the payment
    event ManagerFeeCollected(address indexed to, uint256 amount, uint256 friction);

    /// @notice Pulls USDC from the vault into the float
    /// @dev Vault only; the vault approves the core first. Reverts while the core is paused
    /// @param amount The USDC to pull, in USDC 6 dp
    function putFloat(uint256 amount) external;

    /// @notice Pays USDC out of the float to the vault
    /// @dev Vault only. Reverts above maxDraw or while the core is paused. Pays less than amount when
    /// the free float cannot absorb the venue's rounding
    /// @param amount The USDC to pay, in USDC 6 dp
    /// @return delivered The USDC sent, amount less the rounding the float could not absorb
    function drawFloat(uint256 amount) external returns (uint256 delivered);

    /// @notice Holds back up to ceiling of the float for the vault's fulfilled redemptions
    /// @dev Vault only. Reserves less rather than reverting when the float is short
    /// @param ceiling The most to reserve, in USDC 6 dp
    /// @return reserved The amount reserved, in USDC 6 dp
    function reserveFloat(uint256 ceiling) external returns (uint256 reserved);

    /// @notice Releases reserved USDC that no redemption can collect
    /// @dev Vault only. Moves no USDC. Reverts above the amount reserved
    /// @param amount The USDC to release, in USDC 6 dp
    function releaseFloat(uint256 amount) external;

    /// @notice Moves the vault's fees out of the float into the manager's balance
    /// @dev Vault only. Books as much as the unreserved float covers and never reverts on a short float
    /// @param amount The fees to book, in USDC 6 dp
    /// @return booked The amount booked, in USDC 6 dp
    function accrueManagerFee(uint256 amount) external returns (uint256 booked);

    /// @notice Pays amount of the booked manager fees to to
    /// @dev Owner only, through governance. Reverts while the core is globally paused. It pays to rather than
    /// the caller because a call relayed through VifiGovernance.execute arrives from the governance contract
    /// itself. If the dollars sit in an AYC venue, the payout withdraws them and the float bears the friction
    /// @param to The recipient, normally the Owner itself. Never zero
    /// @param amount The fees to collect, in USDC 6 dp, at most the booked fees
    function collectManagerFee(address to, uint256 amount) external;

    /// @notice Returns the vault's net asset value
    /// @dev Reverts when called from inside another core call. Reads each currency's vpAMM price, which
    /// a swap moves
    /// @return The value, in WAD
    function nav() external view returns (uint256);

    /// @notice Returns nav in USDC
    /// @dev Reads each currency's vpAMM price, which a swap moves
    /// @return The value, in USDC 6 dp, rounded down
    function navL() external view returns (uint256);

    /// @notice Returns the most the vault can draw now
    /// @dev The float less any loss not yet marked
    /// @return The amount, in USDC 6 dp
    function maxDraw() external view returns (uint256);

    /// @notice Returns the float the core can deploy into currencies or venues
    /// @dev The float less reservations and the buffer floor; zero rather than negative
    /// @return The amount, in USDC 6 dp
    function deployableFloat() external view returns (uint256);

    /// @notice Returns the vault's reservations and whether they are covered
    /// @dev Reverts when called from inside another core call
    /// @return reserved The amount reserved, in USDC 6 dp
    /// @return backing The part of reserved the float can pay now, in USDC 6 dp
    /// @return lossMarked True when no loss is waiting to be marked
    function vaultLiquidity() external view returns (uint256 reserved, uint256 backing, bool lossMarked);
}
