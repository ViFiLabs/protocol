// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {DataTypes} from "src/utils/DataTypes.sol";

/// @notice Interface for the core's registry of AYC venues
interface IAYCRegistry {
    /// @notice Emitted when a venue is listed
    /// @param adapter The venue's adapter
    /// @param params The venue's principal cap, in USDC 6 dp, and gain ceiling, in bps
    event AdapterListed(address indexed adapter, DataTypes.AdmissionParams params);

    /// @notice Emitted when a venue is delisted
    /// @param adapter The venue's adapter
    event AdapterDelisted(address indexed adapter);

    /// @notice Emitted when a venue's valuation cannot be read while marking or paying out
    /// @dev The venue is valued at its last mark and skipped for withdrawals
    /// @param adapter The venue's adapter
    /// @param heldValue The value at the venue's last mark, in USDC 6 dp
    event AdapterUnreadable(address indexed adapter, uint256 heldValue);

    /// @notice Lists a venue the core can deposit idle USDC into
    /// @dev Governance only, through the Curator. Moves no funds
    /// @param venue The venue's adapter
    /// @param params The venue's principal cap, in USDC 6 dp, and gain ceiling, in bps
    function listAdapter(address venue, DataTypes.AdmissionParams calldata params) external;

    /// @notice Delists an empty venue
    /// @dev Governance only, through the Curator. Reverts unless the venue holds nothing and its
    /// valuation reads zero
    /// @param venue The venue's adapter
    function delistAdapter(address venue) external;

    /// @notice Deposits idle USDC into a listed venue
    /// @dev Governance only, through the Allocator. Reverts past the venue's principal cap or while
    /// the core is paused
    /// @param venue The venue's adapter
    /// @param amount The USDC to deposit, in USDC 6 dp
    function deployIdle(address venue, uint256 amount) external;

    /// @notice Returns a venue's principal cap and gain ceiling
    /// @param venue The venue's adapter
    /// @return params The principal cap, in USDC 6 dp, and gain ceiling, in bps; zero if not listed
    function admissionParams(address venue) external view returns (DataTypes.AdmissionParams memory params);

    /// @notice Returns the number of listed venues
    /// @return count The number of venues
    function adapterCount() external view returns (uint256 count);

    /// @notice Returns the venue at index, in payment order
    /// @param index The venue's position in the list
    /// @return venue The venue's adapter
    function adapters(uint256 index) external view returns (address venue);

    /// @notice Returns what the core's AYC venues are worth
    /// @dev Reads each venue's own valuation, which can be manipulated; never use it as a settlement
    /// price. A venue that cannot be read counts at its last mark
    /// @return total The value, in USDC 6 dp
    function aycValue() external view returns (uint256 total);

    /// @notice Returns aycValue and the venues that could not be read
    /// @dev Subject to the same manipulation as aycValue
    /// @return total The value, in USDC 6 dp
    /// @return unreadable The venues that could not be read, in payment order
    function aycStatus() external view returns (uint256 total, address[] memory unreadable);
}
