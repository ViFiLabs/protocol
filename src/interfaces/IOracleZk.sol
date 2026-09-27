// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {DataTypes} from "src/utils/DataTypes.sol";

interface IOracleZk {
    event RatePublished(bytes32 indexed currencyId, uint256 rate, uint64 publishedAt, address indexed submitter);
    event SourceBound(
        bytes32 indexed currencyId, address indexed verifier, string trustedUrlPrefix, bytes32 parametersHash
    );

    /**
     * @notice Bind or replace one currency's proof source.
     * @dev    Only the gate that deployed this contract can call, from OracleGate.bindSource,
     *         which is Curator-gated. A replacement keeps the latest print, so a new proof must
     *         still be newer than it. The request hash must cover the exact HTTP parameters,
     *         including currency, quote direction, URL, method, and response extraction rules.
     *         A valid proof establishes origin, not economic correctness. The gate applies policy.
     * @param  currencyId keccak256(bytes(currencyName)), as in ViFiFactory.
     * @param  source     Reclaim verifier (a proof it reverts on or answers false for is invalid),
     *                    HTTPS prefix ending in a slash, and keccak256 of the exact request JSON bytes.
     */
    function registerSource(bytes32 currencyId, DataTypes.OracleSource calldata source) external;

    /**
     * @notice Publish a source-attested rate for a currency and ask the gate to judge it.
     * @dev    Permissionless: anyone holding a valid proof may submit. Reverts on any provenance
     *         failure: bad proof, wrong source, missing or malformed rate, or a signed time that
     *         is not newer than the stored one or lies in the future. Applies no ViFi policy.
     *         A published print that fails the gate's guard stays published and rejected; the
     *         accepted rate is unchanged. Rate text uses a dot for decimals and optional,
     *         correctly grouped thousands commas.
     * @param  currencyId       Registered currency identifier.
     * @param  reclaimRateProof abi.encode(Reclaim.Proof): an HTTP proof of the approved request whose
     *                          context carries extractedParameters.rate, fiat units per USD.
     */
    function publishRate(bytes32 currencyId, bytes calldata reclaimRateProof) external;

    /**
     * @notice Read the latest verified publication, including observations rejected by the gate.
     * @dev    Do not use this value for settlement or pricing. Read the gate's accepted rate.
     * @param  currencyId Currency identifier.
     * @return rate Fiat per USD, 18 decimals; zero before the first publication.
     * @return publishedAt Signed claim time, Unix seconds; not the date printed on the page.
     */
    function latestPrint(bytes32 currencyId) external view returns (uint256 rate, uint64 publishedAt);

    /**
     * @notice Read a currency's immutable source configuration.
     * @param  currencyId Currency identifier.
     * @return verifier Reclaim verifier; zero if unregistered.
     * @return trustedUrlPrefix Approved HTTPS prefix.
     * @return parametersHash Hash of the approved request bytes.
     */
    function sources(bytes32 currencyId)
        external
        view
        returns (address verifier, string memory trustedUrlPrefix, bytes32 parametersHash);

    /**
     * @notice The chain's OracleGate, which deployed this contract and is the only registrar.
     * @return value The gate address.
     */
    function gate() external view returns (address value);
}
