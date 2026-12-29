// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

/// @notice Interface for the core as custodian of the vifiUSDC vault's float
interface ICustodian {
    /// @notice Emitted when the vault draws USDC out of the float
    /// @dev The float falls by amount plus absorbed. The reservation falls by fromReserve. The deposit and
    /// reservation doors have no event of their own: the vault's Deposit and EpochFunded events carry the
    /// same amounts
    /// @param amount The USDC the vault asked for, in USDC 6 dp
    /// @param absorbed The venue friction the free float bore on top of amount, in USDC 6 dp
    /// @param delivered The USDC sent to the vault, in USDC 6 dp. Below amount by the tolerated residue and by
    /// the friction the free float could not bear
    /// @param fromReserve The part of the reservation the draw released, in USDC 6 dp
    event FloatDrawn(uint256 amount, uint256 absorbed, uint256 delivered, uint256 fromReserve);

    /// @notice Emitted when the vault releases reserved USDC that no redemption can collect
    /// @param amount The reservation released, in USDC 6 dp. The float does not move
    event FloatReleased(uint256 amount);

    /// @notice Emitted when the vault moves its fees out of the float into the manager's balance
    /// @param booked The fees booked, in USDC 6 dp. The float falls and the purse rises by this amount
    event ManagerFeeAccrued(uint256 booked);

    /// @notice Pulls USDC from the vault into the float
    /// @dev Vault only; the vault approves the core first. The Guardian pause does not stop it here; the
    /// vault's own entries refuse while the protocol is paused
    /// @param amount The USDC to pull, in USDC 6 dp
    function putFloat(uint256 amount) external;

    /// @notice Pays USDC out of the float to the vault
    /// @dev Vault only. Reverts above the payable float. The Guardian pause does not stop it here; the
    /// vault's own entries refuse while the protocol is paused. A priced claim
    /// may receive one raw USDC unit less when that is the remaining unmarked valuation residue.
    /// Venue rounding can also reduce payment when the free float cannot absorb it. When idle USDC falls
    /// short, the venues pay the rest, each call under that venue's own gas cap; before each venue it asks,
    /// the call reverts as a whole if the gas left is below what that venue's capped calls can use
    /// @param amount The USDC to pay, in USDC 6 dp
    /// @return delivered The USDC sent, after any unabsorbed rounding or tolerated residue
    function drawFloat(uint256 amount) external payable returns (uint256 delivered); // MUTATION: payable, the pair of MetaVifi 2842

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

    /// @notice Returns the vault's net asset value
    /// @dev Reverts when called from inside another core call. Values circulating fiat at its gross
    /// exit value, which can change with issuance and pool depth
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
    /// @return backing The part of reserved the float can pay now, in USDC 6 dp; one raw unit
    ///         of valuation residue does not reduce this claim
    /// @return lossMarked True when the unmarked residual is at most one raw USDC unit
    function vaultLiquidity() external view returns (uint256 reserved, uint256 backing, bool lossMarked);

    /// @notice Returns the float
    /// @dev The vault's dollars not committed to any currency, whether idle or placed in a yield venue.
    /// Includes the amount reserved for redemptions; maxDraw and deployableFloat are what can actually move
    /// @return The float, in USDC 6 dp
    function aU() external view returns (uint256);

    /// @notice Returns the float reserved for the vault's fulfilled redemptions
    /// @dev Only drawFloat may spend it; the core's other uses of the float stop short of it
    /// @return The amount reserved, in USDC 6 dp
    function aResU() external view returns (uint256);

    /// @notice Returns the manager fees booked and not yet collected
    /// @dev Held apart from the float and not reduced by losses, so the vault's holders bear a loss before
    /// these fees do
    /// @return The fees, in USDC 6 dp
    function tU() external view returns (uint256);
}
