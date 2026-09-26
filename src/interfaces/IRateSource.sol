// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

interface IRateSource {
    /**
     * @notice Read a currency's reference rate, fiat units per USD, 18 decimals.
     * @dev    OracleGate returns the last accepted value even when stale. Consumers must
     *         also check isStale before applying the funding factor. A trusted source can
     *         report incorrect data; a proof establishes origin only.
     * @param  currencyId keccak256(bytes(currencyName)).
     * @return value Last accepted reference rate, including when stale; zero if unregistered.
     */
    function rate(bytes32 currencyId) external view returns (uint256 value);

    /**
     * @notice Read whether funding must use lambda = 1 because the currency's rate is stale.
     * @dev    For OracleGate, time is measured from acceptance, not from proof publication.
     * @param  currencyId keccak256(bytes(currencyName)).
     * @return stale True when normal funding must be disabled.
     */
    function isStale(bytes32 currencyId) external view returns (bool stale);
}
