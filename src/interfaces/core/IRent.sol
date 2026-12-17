// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

// The highest vault share of a fee, in bps: all of it. Registration and setAlphaBps both refuse a larger value
uint256 constant MAX_ALPHA_BPS = 10_000;

/// @notice Interface for Guarantor rent
interface IRent {
    /// @notice Emitted when a Guarantor's rent is paid
    /// @param ccy The currency the rent accrued in
    /// @param holder The Guarantor paid
    /// @param usdcOut The amount paid, in USDC 6 dp
    event RentClaimed(bytes32 indexed ccy, address indexed holder, uint256 usdcOut);

    /// @notice Emitted when a currency's fee split between the vault and its Guarantors changes. Only fees booked
    /// after the change use the new split
    /// @param ccy The currency
    /// @param oldAlphaBps The vault's share of the fee before the change, in bps
    /// @param newAlphaBps The vault's share of the fee after the change, in bps
    event AlphaBpsSet(bytes32 indexed ccy, uint256 oldAlphaBps, uint256 newAlphaBps);

    /// @notice Sets the share of ccy's fee that goes to the vault; the Guarantors get the rest as rent
    /// @dev Curator only, with the Curator's delay, so the Guardian can cancel it. Reverts for a terminated
    /// currency. Only fees booked after the call use the new split: rent already accrued and the vault's
    /// share already booked are not rewritten. Zero sends the whole fee to the Guarantors and 10_000 sends it
    /// all to the vault, while the currency has live Guarantor shares. With none, the whole fee goes to the vault at
    /// any value
    /// @param ccy The currency to change
    /// @param alphaBps The vault's share of the fee, in bps, at most 10_000
    function setAlphaBps(bytes32 ccy, uint256 alphaBps) external;

    /// @notice Pays holder the rent their position in id has accrued
    /// @dev Permissionless; the payout always goes to holder, not the caller. After a loss writes id's rent
    /// down, every Guarantor is paid the same share of its rent. Reverts while rent stands and a loss past the
    /// Vault's books is not written off yet: realizeForLoss or markYield writes it off, and until then the claim
    /// waits for a later mark to place the loss or for the venue to recover. Reverts with
    /// Core__ClaimWaitsForFrozenVenue while an unreadable or stale venue still carries a nonzero last mark inside
    /// its freeze window, the state in which the vault refuses to price. The window runs from the first mark that
    /// sees the silence, so the refusal lasts until that mark and its window have passed, or until the venue
    /// answers again; after that the claim pays again. Before it reads the venues for that check, and before each
    /// venue it pays from when idle USDC does not cover the payment, the call reverts as a whole if the gas left
    /// is below what that read or that venue's capped calls can use. A venue's rounding on the
    /// payout is borne by the Vault, not the rent; the call reverts with Core__FrictionExceedsFloat when the Vault's
    /// books cannot bear it
    /// @param id The currency the rent accrued in
    /// @param holder The Guarantor to pay
    /// @return usdcOut The amount paid, in USDC 6 dp
    function claimRent(bytes32 id, address holder) external returns (uint256 usdcOut);

    /// @notice Returns the rent accumulator for id
    /// @param id The currency to read
    /// @return The accumulated rent per share, in WAD dollars scaled by 1e18
    function rentIndex(bytes32 id) external view returns (uint256);
}
