// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

/// @notice Interface for a source of each currency's reference rate
interface IRateSource {
    /// @notice Returns a currency's live reference rate
    /// @dev Oracle-derived. Returns the last accepted rate even when it is stale. OracleGate serves an
    /// accepted print only ACTIVATION_DELAY after accepting it, so a print
    /// published in a transaction does not price that transaction. A proven rate shows where it came from,
    /// not that it is correct
    /// @param currencyId The currency, as keccak256(bytes(currencyName))
    /// @return value The rate, fiat per USD, WAD; zero if the currency is not registered
    function rate(bytes32 currencyId) external view returns (uint256 value);

    /// @notice Returns whether a currency's rate is stale
    /// @dev Staleness does not change the funding rate. Admission and OTC fills require a fresh rate.
    /// OracleGate counts the age from
    /// when the live rate went live: an accepted print at the end of its activation delay, an unchanged print
    /// when it is accepted. A pending print does not refresh it. The age does not start from when the rate
    /// was observed. An unregistered currency reads as stale
    /// @param currencyId The currency, as keccak256(bytes(currencyName))
    /// @return stale True when the rate has exceeded its freshness bound
    function isStale(bytes32 currencyId) external view returns (bool stale);

    /// @notice Returns whether an accepted print is waiting to become the stored live rate
    /// @dev True from acceptance until a poke commits the print, so it stays true for a while after the
    /// deadline, when rate already serves the print. The OTC desk does not fill while it is true
    /// @param currencyId The currency, as keccak256(bytes(currencyName))
    /// @return pending True while a print is pending
    function isPending(bytes32 currencyId) external view returns (bool pending);
}
