// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {Reclaim} from "@reclaim/Reclaim.sol";
import {OracleZkStorage} from "src/oracle/OracleZkStorage.sol";
import {IMetaVifi} from "src/interfaces/IMetaVifi.sol";
import {IOracleZk} from "src/interfaces/IOracleZk.sol";
import {IOracleGate} from "src/interfaces/IOracleGate.sol";
import {ReclaimProofUtils} from "src/lib/ReclaimProofUtils.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";

/*
  ___                 _      ______ _
 / _ \ _ __ __ _  ___| | ___|__  /| | __
| | | | '__/ _` |/ __| |/ _ \ / / | |/ /
| |_| | | | (_| | (__| |  __// /_ |   <
 \___/|_|  \__,_|\___|_|\___/____||_|\_\
*/
contract OracleZk is OracleZkStorage, IOracleZk, ReentrancyGuard {
    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                           Modifiers Definition                     */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/
    modifier onlyGate() {
        _onlyGate();
        _;
    }

    function _onlyGate() internal view {
        require(msg.sender == i_gate, Errors.OracleZk__OnlyGate(msg.sender));
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                               Constructor                          */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/
    constructor() OracleZkStorage() {}

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                            External functions                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/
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
        s_proofRequests[currencyId] = request;
        emit IMetaVifi.ProofRequestBound(currencyId, request.verifier, request.trustedUrlPrefix, request.parametersHash);
    }

    /// @inheritdoc IOracleZk
    function publishRate(bytes32 currencyId, bytes calldata reclaimRateProof) external nonReentrant {
        DataTypes.RateProofRequestParams memory request = s_proofRequests[currencyId];
        require(request.verifier != address(0), Errors.OracleZk__ProofRequestUnbound(currencyId));
        Reclaim.Proof memory proof = abi.decode(reclaimRateProof, (Reclaim.Proof));
        require(
            keccak256(bytes(proof.claimInfo.provider)) == keccak256("http")
                && keccak256(bytes(proof.claimInfo.parameters)) == request.parametersHash,
            Errors.OracleZk__WrongProofRequest()
        );
        string memory url = ReclaimProofUtils.extractTopLevelStringField(proof.claimInfo.parameters, "url");
        require(ReclaimProofUtils.startsWith(url, request.trustedUrlPrefix), Errors.OracleZk__WrongProofRequest());
        string memory rawRate =
            ReclaimProofUtils.extractNestedStringField(proof.claimInfo.context, "extractedParameters", "rate");
        require(bytes(rawRate).length != 0, Errors.OracleZk__RateNotInProof());
        // parseRate refuses zero and anything above uint128, so the cast below is exact.
        uint256 rate = ReclaimProofUtils.parseRate(rawRate);
        uint64 publishedAt = proof.signedClaim.claim.timestampS;
        require(publishedAt != 0 && publishedAt <= block.timestamp, Errors.OracleZk__InvalidTimestamp());
        require(
            publishedAt > s_prints[currencyId].publishedAt,
            Errors.OracleZk__ProofNotNewer(publishedAt, s_prints[currencyId].publishedAt)
        );

        // A signed timestamp is part of the claim. Strict increase prevents replay per currency.
        // forge-lint: disable-next-line(unsafe-typecast) , parseRate refuses zero and anything above uint128, so the cast is exact
        s_prints[currencyId] = DataTypes.OraclePrint(uint128(rate), publishedAt);
        _verify(request.verifier, proof);
        emit IMetaVifi.RatePublished(currencyId, rate, publishedAt, msg.sender);
        // A gate revert rolls back the publication. A policy rejection does not revert.
        IOracleGate(i_gate).poke(currencyId);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                             Getter functions                       */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/
    /// @inheritdoc IOracleZk
    function latestPrint(bytes32 currencyId) external view returns (uint256 rate, uint64 publishedAt) {
        DataTypes.OraclePrint storage print = s_prints[currencyId];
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
    function gate() external view returns (address) {
        return i_gate;
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                             Internal helpers                       */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/
    /// @dev A proof is valid when the verifier call does not revert. The deployed Reclaim verifier
    /// (reclaim-solidity-sdk) refuses a bad proof with a `require` and declares `returns (bool)`
    /// without ever setting it, so it answers `false` for every valid proof; its return value
    /// carries no meaning and is ignored. A plain CALL, not STATICCALL: that verifier is
    /// `nonpayable`. Reentry is blocked by `nonReentrant`, and the print is stored before this call.
    function _verify(address verifier, Reclaim.Proof memory proof) internal {
        (bool ok, bytes memory result) = verifier.call(abi.encodeCall(Reclaim.verifyProof, (proof)));
        if (!ok) {
            assembly ("memory-safe") {
                revert(add(result, 32), mload(result))
            }
        }
    }
}
