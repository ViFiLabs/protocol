// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {DataTypes} from "src/utils/DataTypes.sol";

/// @notice Interface for OracleZk, which verifies source-attested rate proofs and stores the latest print
interface IOracleZk {
    /// @notice Emitted when OracleZk stores a verified print; the gate judges it in the same call, and an
    /// accepted print goes live only after the gate's activation delay
    /// @param currencyId The currency
    /// @param rate The proven rate, fiat per USD, WAD
    /// @param publishedAt The proof's signed claim time, Unix seconds
    /// @param observedAt 00:00 UTC of the date the source observed the rate, Unix seconds
    /// @param submitter Whoever submitted the proof
    event RatePublished(
        bytes32 indexed currencyId, uint256 rate, uint64 publishedAt, uint256 observedAt, address indexed submitter
    );

    /// @notice Emitted when the Curator binds or replaces a currency's proof request
    /// @param currencyId The currency
    /// @param verifier The Reclaim verifier proofs must pass
    /// @param trustedUrlPrefix The HTTPS prefix the request URL must start with
    /// @param parametersHash The keccak256 of the one approved request JSON
    event ProofRequestBound(
        bytes32 indexed currencyId, address indexed verifier, string trustedUrlPrefix, bytes32 parametersHash
    );

    /// @notice Binds or replaces one currency's proof request
    /// @dev Only the gate that deployed this contract can call, from OracleGate.bindProofRequest, which is
    /// Curator only. Each call deletes the stored print, so a print proven under an earlier request is never
    /// judged, and a new proof must only be newer than the gate's last accepted print. The
    /// request hash must cover the exact HTTP parameters, including the currency, quote direction, URL,
    /// method and response extraction rules. The extraction must capture the source's observation date as
    /// date, next to the rate, with a pattern that matches any date, so one hash covers every day's proof.
    /// A valid proof establishes where a rate came from, not that it is economically correct; the gate
    /// applies policy
    /// @param currencyId The currency, as keccak256(bytes(currencyName)), as in ViFiFactory
    /// @param request The Reclaim verifier (a proof it reverts on is invalid; it must expose currentEpoch,
    /// or every publish reverts), the HTTPS prefix ending in a slash, and the keccak256 of the exact request
    /// JSON bytes
    function registerProofRequest(bytes32 currencyId, DataTypes.RateProofRequestParams calldata request) external;

    /// @notice Publishes a source-attested rate for a currency and asks the gate to judge it
    /// @dev Permissionless: anyone holding a valid proof may submit. Reverts on any provenance failure: a bad
    /// proof, the wrong request, a missing or malformed rate, a missing or malformed observation date, a
    /// date after the claim time or older than MAX_SOURCE_AGE at this block, a signed time in the future or
    /// not newer than the gate's last accepted print (lastAcceptedPublishedAt), or a claim that does not
    /// name the verifier's current epoch, so a proof signed before a witness rotation must be fetched
    /// again. A proof signed today that carries an old observation date is refused, so a stalled source
    /// cannot keep the gate's rate fresh. Applies no other ViFi policy: a print that fails the gate's
    /// guard stays stored and rejected. An accepted print does not change the gate's rate in this call; it
    /// goes live after the gate's activation delay. Rate text uses a dot for decimals and optional,
    /// correctly grouped thousands commas. The date text is a full English month name, a two-digit day and
    /// a four-digit year joined by dashes, for example December-04-2026, and counts from 00:00 UTC; the
    /// date is the source's own claim about its data, vouched for only as far as the source is trusted
    /// @param currencyId The registered currency
    /// @param reclaimRateProof abi.encode(Reclaim.Proof): an HTTP proof of the approved request whose context
    /// carries extractedParameters.rate, in fiat units per USD, and extractedParameters.date
    function publishRate(bytes32 currencyId, bytes calldata reclaimRateProof) external;

    /// @notice Returns the latest stored publication, including a print the gate rejected
    /// @dev Never use this value for settlement or pricing; read the gate's rate instead. It can move back in
    /// time: an older proof that is still newer than the gate's last accepted print replaces it. A print
    /// signed under a verifier epoch other than the verifier's current one reads as no print, so after a
    /// witness rotation a proof signed under the new epoch is needed before the gate judges a print again.
    /// A print whose source observation date has aged past MAX_SOURCE_AGE reads as no print too. Reads the verifier, so a verifier that reverts on currentEpoch makes this revert while a print is
    /// stored
    /// @param currencyId The currency
    /// @return rate Fiat per USD, WAD; zero before the first publication, after a rebind, and for a print of
    /// a retired epoch or an expired source observation
    /// @return publishedAt The signed claim time, Unix seconds; not the date printed on the page
    function latestPrint(bytes32 currencyId) external view returns (uint256 rate, uint64 publishedAt);

    /// @notice Returns a currency's bound proof request
    /// @param currencyId The currency
    /// @return verifier The Reclaim verifier; zero if none is bound
    /// @return trustedUrlPrefix The approved HTTPS prefix
    /// @return parametersHash The hash of the approved request bytes
    function proofRequests(bytes32 currencyId)
        external
        view
        returns (address verifier, string memory trustedUrlPrefix, bytes32 parametersHash);

    /// @notice Returns the chain's OracleGate, which deployed this contract and is its only registrar
    /// @return value The gate address
    function gate() external view returns (address value);
}
