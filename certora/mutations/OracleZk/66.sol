/* ── MUTATION OracleZk #66 ──────────────────────────────
 * @desc:   publishRate refuses a parsed rate above 2^64 - 1, a bound on the rate's value that belongs to the gate, not to the proof's provenance.
 * @rules:  rvOzPublishRateRefusesOnlyForItsProvenanceTheSourceDateTheFloorOrTheEpoch
 * @conf:   certora/confs/oracle/OracleZk/properties_fixed_publish_dated.conf
 * @target: certora/munged/oracle/OracleZk.sol
 * Was:     uint256 rate = ReclaimProofUtils.parseRate(rawRate);   (:90)
 * Now:     uint256 rate = ReclaimProofUtils.parseRate(rawRate); require(rate <= type(uint64).max, Errors.OracleZk__RateNotInProof());
 * ────────────────────────────────────────────────────────────────────*/
// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ReentrancyGuardTransient} from "@openzeppelin/contracts/utils/ReentrancyGuardTransient.sol";
import {Reclaim} from "@reclaim/Reclaim.sol";
import {OracleZkStorage} from "src/oracle/OracleZkStorage.sol";
import {IOracleZk} from "src/interfaces/IOracleZk.sol";
import {IOracleGate} from "src/interfaces/IOracleGate.sol";
import {ReclaimProofUtils} from "src/lib/ReclaimProofUtils.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";
import {UUPSLogic} from "src/utils/UUPSLogic.sol";

/*
  ___                 _      ______ _
 / _ \ _ __ __ _  ___| | ___|__  /| | __
| | | | '__/ _` |/ __| |/ _ \ / / | |/ /
| |_| | | | (_| | (__| |  __// /_ |   <
 \___/|_|  \__,_|\___|_|\___/____||_|\_\
*/
contract OracleZk is OracleZkStorage, IOracleZk, ReentrancyGuardTransient, UUPSLogic {
    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                           Modifiers Definition                     */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/
    modifier onlyGate() {
        _onlyGate();
        _;
    }

    function _onlyGate() internal view {
        require(msg.sender == s_gate, Errors.OracleZk__OnlyGate(msg.sender));
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                               Constructor                          */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/
    constructor(address _core) UUPSLogic(_core, DataTypes.UpgradeKind.OracleZk) {}

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                            External functions                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/
    /// @inheritdoc IOracleZk
    function initialize() external initializer {
        s_gate = msg.sender;
    }

    /// @inheritdoc IOracleZk
    function registerProofRequest(bytes32 currencyId, DataTypes.RateProofRequestParams calldata request)
        external
        onlyGate
    {
        require(request.verifier.code.length != 0, Errors.Oracle__InvalidDependency(request.verifier));
        require(
            request.parametersHash != bytes32(0) && ReclaimProofUtils.validUrlPrefix(request.trustedUrlPrefix),
            Errors.OracleZk__InvalidProofRequest()
        );
        require(
            request.maxSourceAge >= MIN_SOURCE_AGE && request.maxSourceAge <= MAX_SOURCE_AGE_LIMIT,
            Errors.OracleZk__SourceAgeOutOfRange(request.maxSourceAge)
        );
        s_proofRequests[currencyId] = request;
        // The stored print was proven under the replaced request, so it must not be judged again.
        delete s_prints[currencyId];
        emit IOracleZk.ProofRequestBound(
            currencyId,
            request.verifier,
            request.trustedUrlPrefix,
            request.parametersHash,
            request.dateFormat,
            request.maxSourceAge
        );
    }

    /// @inheritdoc IOracleZk
    function publishRate(bytes32 currencyId, bytes calldata reclaimRateProof) external nonReentrant {
        DataTypes.RateProofRequestParams memory request = s_proofRequests[currencyId];
        require(request.verifier != address(0), Errors.OracleZk__ProofRequestUnbound(currencyId));
        Reclaim.Proof memory proof = abi.decode(reclaimRateProof, (Reclaim.Proof));
        require(
            _isHttp(proof.claimInfo.provider) // FV: the provider check calls a helper that compares bytes, not hashes
                && keccak256(bytes(proof.claimInfo.parameters)) == request.parametersHash,
            Errors.OracleZk__WrongProofRequest()
        );
        string memory url = ReclaimProofUtils.extractTopLevelStringField(proof.claimInfo.parameters, "url");
        require(ReclaimProofUtils.startsWith(url, request.trustedUrlPrefix), Errors.OracleZk__WrongProofRequest());
        string memory rawRate =
            ReclaimProofUtils.extractNestedStringField(proof.claimInfo.context, "extractedParameters", "rate");
        require(bytes(rawRate).length != 0, Errors.OracleZk__RateNotInProof());
        // parseRate refuses zero and anything above uint128, so the cast below is exact.
        uint256 rate = ReclaimProofUtils.parseRate(rawRate); require(rate <= type(uint64).max, Errors.OracleZk__RateNotInProof()); // MUTATION: a bound on the rate's value
        uint64 publishedAt = proof.signedClaim.claim.timestampS;
        require(publishedAt != 0 && publishedAt <= block.timestamp, Errors.OracleZk__InvalidTimestamp());
        uint256 observedAt = _observedAt(proof.claimInfo.context, publishedAt, request);
        // Proofs are ordered against the newest print the gate accepted, not against the stored print. A stored
        // print the gate rejected must not block an older proof it has not judged.
        uint64 floor = IOracleGate(s_gate).lastAcceptedPublishedAt(currencyId);
        require(publishedAt > floor, Errors.OracleZk__ProofNotNewer(publishedAt, floor));
        // The verifier takes its witnesses from whatever epoch the claim names, so a witness set it has
        // retired could still sign a fresh claim. Only its current epoch may authorize a print.
        uint32 epoch = Reclaim(request.verifier).currentEpoch();
        require(
            proof.signedClaim.claim.epoch == epoch,
            Errors.OracleZk__ClaimEpochNotCurrent(proof.signedClaim.claim.epoch, epoch)
        );

        // A signed timestamp is part of the claim and the gate's floor never falls, so an accepted print can never be
        // published again. A rejected one still above the floor can, and the gate judges it again, as a poke would.
        // forge-lint: disable-next-line(unsafe-typecast) , parseRate caps the rate at uint128 and the date parser caps the year at 9999, so both casts are exact
        s_prints[currencyId] = DataTypes.OraclePrint(uint128(rate), publishedAt, epoch, uint32(observedAt / 1 days));
        _verify(request.verifier, proof);
        emit IOracleZk.RatePublished(currencyId, rate, publishedAt, observedAt, msg.sender);
        // A gate revert rolls back the publication. A policy rejection does not revert.
        IOracleGate(s_gate).poke(currencyId);
    }

    /// @dev Refused while publishRate runs, so the verifier call cannot change the logic part way through.
    function upgradeToAndCall(address newImplementation, bytes memory data) public payable override nonReentrant {
        super.upgradeToAndCall(newImplementation, data);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                             Getter functions                       */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/
    /// @inheritdoc IOracleZk
    function latestPrint(bytes32 currencyId) external view returns (uint256 rate, uint64 publishedAt) {
        DataTypes.OraclePrint storage print = s_prints[currencyId];
        if (print.rate == 0) return (0, 0);
        // A print signed under an epoch the verifier has since retired reads as no print, so the gate never
        // judges it. A republished print under the current epoch replaces it.
        if (Reclaim(s_proofRequests[currencyId].verifier).currentEpoch() != print.epoch) return (0, 0);
        // A print whose source observation has aged past the currency's maxSourceAge reads as no print too, so
        // a gate judging it later sees the same age limit as the publication did.
        if (block.timestamp - uint256(print.observedDay) * 1 days > s_proofRequests[currencyId].maxSourceAge) {
            return (0, 0);
        }
        return (print.rate, print.publishedAt);
    }

    /// @inheritdoc IOracleZk
    function proofRequests(bytes32 currencyId)
        external
        view
        returns (address verifier, string memory trustedUrlPrefix, bytes32 parametersHash)
    {
        DataTypes.RateProofRequestParams storage request = s_proofRequests[currencyId];
        return (request.verifier, request.trustedUrlPrefix, request.parametersHash);
    }

    /// @inheritdoc IOracleZk
    function sourceDatePolicy(bytes32 currencyId)
        external
        view
        returns (DataTypes.SourceDateFormat dateFormat, uint64 maxSourceAge)
    {
        DataTypes.RateProofRequestParams storage request = s_proofRequests[currencyId];
        return (request.dateFormat, request.maxSourceAge);
    }

    /// @inheritdoc IOracleZk
    function gate() external view returns (address) {
        return s_gate;
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                             Internal helpers                       */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/
    /// @dev The source's observation date as 00:00 UTC of that day. The proof must carry one in the request's
    /// format, the claim must not predate it, and it must be no older than the request's maxSourceAge at this
    /// block. A proof signed today that carries an old date is refused here, so it never renews the gate's
    /// clock.
    function _observedAt(string memory context, uint64 publishedAt, DataTypes.RateProofRequestParams memory request)
        internal
        view
        returns (uint256 observedAt)
    {
        string memory rawDate = ReclaimProofUtils.extractNestedStringField(context, "extractedParameters", "date");
        require(bytes(rawDate).length != 0, Errors.OracleZk__ObservationDateNotInProof());
        observedAt = ReclaimProofUtils.parseDate(rawDate, request.dateFormat);
        require(observedAt <= publishedAt, Errors.OracleZk__ObservationAfterClaim(observedAt, publishedAt));
        // publishedAt is at most block.timestamp, so the subtraction cannot underflow.
        require(
            block.timestamp - observedAt <= request.maxSourceAge,
            Errors.OracleZk__SourceObservationTooOld(observedAt, block.timestamp - request.maxSourceAge)
        );
    }

    /// @dev A proof is valid when the verifier call does not revert. The return value is ignored: the
    /// deployed Reclaim verifier never sets it, so it reads false even for a valid proof. A plain call,
    /// not a static call, because that verifier is not declared view. nonReentrant blocks reentry, and the
    /// print is stored before this call.
    function _verify(address verifier, Reclaim.Proof memory proof) internal {
        (bool ok, bytes memory result) = verifier.call(abi.encodeCall(Reclaim.verifyProof, (proof)));
        if (!ok) {
            assembly ("memory-safe") {
                revert(add(result, 32), mload(result))
            }
        }
    }
    // FV: helper added for the specification; it accepts exactly the providers the hash compare of publishRate does
    function _isHttp(string memory p) internal pure returns (bool) { // FV: the provider is "http"
        bytes memory b = bytes(p); // FV: the provider's bytes
        return b.length == 4 && b[0] == "h" && b[1] == "t" && b[2] == "t" && b[3] == "p"; // FV: byte compare
    } // FV: end of the helper
}
