// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

/// @notice Interface for a source of each currency's reference rate
interface IRateSource {
    /// @notice Returns a currency's reference rate
    /// @dev Oracle-derived. Returns the last accepted rate even when it is stale, so check isStale before
    /// using it for funding. A proven rate shows where it came from, not that it is correct
    /// @param currencyId The currency, as keccak256(bytes(currencyName))
    /// @return value The rate, fiat per USD, WAD; zero if the currency is not registered
    function rate(bytes32 currencyId) external view returns (uint256 value);

    /// @notice Returns whether a currency's rate is stale
    /// @dev While it is stale, consumers must not apply the funding factor. OracleGate counts the age from
    /// when it accepted the rate, not from when the rate was observed, and reports an unregistered currency
    /// as stale
    /// @param currencyId The currency, as keccak256(bytes(currencyName))
    /// @return stale True when normal funding must be disabled
    function isStale(bytes32 currencyId) external view returns (bool stale);
}
