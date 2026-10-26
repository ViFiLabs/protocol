// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {DataTypes} from "src/utils/DataTypes.sol";
import {GenesisMath} from "src/math/GenesisMath.sol";

/// @notice Interface for the core's registry of currencies
interface IRegistry {
    /// @notice Writes a new currency into the registry and runs its genesis
    /// @dev ViFiFactory only. Draws the float's share of the genesis stake, mints the starting FT and RT, puts
    /// them into the vpAMM as a position the core owns, and keeps the Issuer's FT on the core until the keeper
    /// seeds the ssAMM. Reverts if id is already registered, if thetaMin is outside the allowed range, or while
    /// the core is paused
    /// @param id The currency, as keccak256(bytes(currencyName))
    /// @param c The registry entry the factory built
    /// @param g The genesis amounts the factory computed
    /// @param thetaMin The currency's theta floor, WAD
    function registerCurrency(bytes32 id, DataTypes.Currency memory c, GenesisMath.Genesis memory g, uint256 thetaMin)
        external;

    /// @notice Returns the full registry entry for id
    /// @dev Reverts for an unregistered id. The entry is copied in full, so read a single field through a
    /// dedicated view when one exists
    /// @param id The currency
    /// @return The registry entry
    function currency(bytes32 id) external view returns (DataTypes.Currency memory);

    /// @notice Returns the currency id at index, in registration order
    /// @param index The position in the registry
    /// @return The currency id
    function currencyIds(uint256 index) external view returns (bytes32);
}
