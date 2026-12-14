// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {DataTypes} from "src/utils/DataTypes.sol";
import {GenesisMath} from "src/math/GenesisMath.sol";

/// @notice Interface for the core's registry of currencies
interface IRegistry {
    /// @notice Emitted when a currency is registered
    /// @param id The new currency's id
    /// @param ft The currency's fiat token
    /// @param rt The currency's redemption token
    /// @param thetaMin The currency's initial theta floor, WAD
    /// @param drawn The float the genesis took, in USDC 6 dp
    event CurrencyRegistered(
        bytes32 indexed id, address indexed ft, address indexed rt, uint256 thetaMin, uint256 drawn
    );

    /// @notice Registers a new currency and books its genesis
    /// @dev Factory only. The Guardian pause does not stop it. Takes the vault's part of the genesis
    /// provision out of the float, mints the opening supply into the core's vpAMM reserves and parked books,
    /// and holds the Issuer's genesis fiat on the core until VifiKeeper seeds it into the ssAMM in the same
    /// transaction. Reverts if id is already registered, if the registry already holds eight live currencies
    /// (Core__LiveCurrencyLimitReached) or if the float cannot fund the provision. A terminated currency frees its
    /// place and keeps its registry entry
    /// @param id The new currency's id
    /// @param c The registry entry the factory built
    /// @param g The genesis amounts, already checked feasible by GenesisMath
    /// @param thetaMin The currency's initial theta floor, WAD, as a fraction of the genesis D, within the bounds
    /// set at construction. The Curator can move it later
    function registerCurrency(bytes32 id, DataTypes.Currency memory c, GenesisMath.Genesis memory g, uint256 thetaMin)
        external;

    /// @notice Returns the registry entry for id
    /// @dev Reverts for an unregistered id
    /// @param id The currency to read
    /// @return The full entry
    function currency(bytes32 id) external view returns (DataTypes.Currency memory);

    /// @notice Returns the currency registered at index, in registration order
    /// @param index The position in the registry
    /// @return The currency id
    function currencyIds(uint256 index) external view returns (bytes32);

    /// @notice Returns how many currencies the registry holds
    /// @return The entry count
    function currencyCount() external view returns (uint256);
}
