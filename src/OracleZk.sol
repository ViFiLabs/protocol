// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {Reclaim} from "@reclaim/Reclaim.sol";
import {OracleZkStorage} from "src/OracleZkStorage.sol";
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
    function registerSource(bytes32 currencyId, DataTypes.OracleSource calldata source) external onlyGate {
        require(s_sources[currencyId].verifier == address(0), Errors.OracleZk__CurrencyAlreadyRegistered(currencyId));
        require(source.verifier.code.length != 0, Errors.Oracle__InvalidDependency(source.verifier));
        require(
            source.parametersHash != bytes32(0) && ReclaimProofUtils.validUrlPrefix(source.trustedUrlPrefix),
            Errors.OracleZk__InvalidSource()
        );
        s_sources[currencyId] = source;
        emit SourceBound(currencyId, source.verifier, source.trustedUrlPrefix, source.parametersHash);
    }

    /// @inheritdoc IOracleZk
    function publishRate(bytes32 currencyId, bytes calldata reclaimRateProof) external nonReentrant {
        DataTypes.OracleSource memory source = s_sources[currencyId];
        require(source.verifier != address(0), Errors.OracleZk__CurrencyNotRegistered(currencyId));
        Reclaim.Proof memory proof = abi.decode(reclaimRateProof, (Reclaim.Proof));
        require(
            keccak256(bytes(proof.claimInfo.provider)) == keccak256("http")
                && keccak256(bytes(proof.claimInfo.parameters)) == source.parametersHash,
            Errors.OracleZk__WrongSource()
        );
        string memory url = ReclaimProofUtils.extractTopLevelStringField(proof.claimInfo.parameters, "url");
        require(ReclaimProofUtils.startsWith(url, source.trustedUrlPrefix), Errors.OracleZk__WrongSource());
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
        s_prints[currencyId] = DataTypes.OraclePrint(uint128(rate), publishedAt);
        _verify(source.verifier, proof);
        emit RatePublished(currencyId, rate, publishedAt, msg.sender);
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
    function sources(bytes32 currencyId)
        external
        view
        returns (address verifier, string memory trustedUrlPrefix, bytes32 parametersHash)
    {
        DataTypes.OracleSource storage source = s_sources[currencyId];
        return (source.verifier, source.trustedUrlPrefix, source.parametersHash);
    }

    /// @inheritdoc IOracleZk
    function gate() external view returns (address) {
        return i_gate;
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                             Internal helpers                       */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/
    /// @dev A plain CALL, not STATICCALL: the deployed Reclaim verifier is `nonpayable` and may
    /// write storage. Some versions return `bool`, others return nothing; accept either, refuse
    /// `false`. Reentry is blocked by `nonReentrant`, and the print is stored before this call.
    function _verify(address verifier, Reclaim.Proof memory proof) internal {
        (bool ok, bytes memory result) = verifier.call(abi.encodeCall(Reclaim.verifyProof, (proof)));
        if (!ok) {
            assembly ("memory-safe") {
                revert(add(result, 32), mload(result))
            }
        }
        require(result.length == 0 || abi.decode(result, (bool)), Errors.OracleZk__ProofRejected());
    }
}
