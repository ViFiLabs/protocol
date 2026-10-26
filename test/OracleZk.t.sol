// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {OracleFixture} from "test/utils/OracleFixture.sol";
import {OracleZk} from "src/oracle/OracleZk.sol";
import {Errors} from "src/utils/Errors.sol";
import {IOracleZk} from "src/interfaces/IOracleZk.sol";
import {IOracleGate} from "src/interfaces/IOracleGate.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Reclaim} from "@reclaim/Reclaim.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

// The deployed Base verifier is `nonpayable`: a verifier that writes storage must still work.
contract WritingVerifier {
    uint256 public calls;

    function verifyProof(Reclaim.Proof calldata) external {
        calls++;
    }
}

// The deployed Reclaim verifier's shape: `returns (bool)` but never sets it, so a valid proof
// answers `false`, and a bad proof reverts with a reason.
contract OfficialShapeVerifier {
    bool internal immutable valid;

    constructor(bool _valid) {
        valid = _valid;
    }

    function verifyProof(Reclaim.Proof calldata) external view returns (bool answer) {
        require(valid, "Signature not appropriate");
        return answer;
    }
}

contract ReentrantVerifier {
    OracleZk internal immutable oracle;
    bytes32 internal immutable currencyId;

    constructor(OracleZk _oracle, bytes32 _currencyId) {
        oracle = _oracle;
        currencyId = _currencyId;
    }

    function verifyProof(Reclaim.Proof calldata proof) external {
        oracle.publishRate(currencyId, abi.encode(proof));
    }
}

contract OracleZkTest is OracleFixture {
    function setUp() public {
        deployOracle();
    }

    function test_publishRate_verifiesAndDeliversAtomically() public {
        Reclaim.Proof memory proof = proofFor("129.35", uint32(vm.getBlockTimestamp()));
        vm.expectEmit(true, false, false, true);
        emit IOracleZk.RatePublished(CCY, 129.35e18, uint64(vm.getBlockTimestamp()), address(this));
        oracle.publishRate(CCY, abi.encode(proof));
        (uint256 rate, uint64 timestamp) = oracle.latestPrint(CCY);
        assertEq(rate, 129.35e18);
        assertEq(timestamp, vm.getBlockTimestamp());
        assertEq(gate.rate(CCY), rate);
        assertEq(gate.currencyState(CCY).acceptedAt, vm.getBlockTimestamp());
        (bool accepted,, DataTypes.RejectReason reason) = gate.poke(CCY);
        assertFalse(accepted);
        assertEq(uint8(reason), uint8(DataTypes.RejectReason.ALREADY_ACCEPTED));
    }

    function test_publishRate_publicVerifierCallDoesNotConsumeProof() public {
        Reclaim.Proof memory proof = proofFor("129", uint32(vm.getBlockTimestamp()));
        vm.prank(address(0xBEEF));
        verifier.verifyProof(proof);
        vm.prank(address(0xCAFE));
        oracle.publishRate(CCY, abi.encode(proof));
        assertEq(gate.currencyState(CCY).acceptedPublishedAt, vm.getBlockTimestamp());
    }

    function test_publishRate_newObservationOfUnchangedPageRefreshesClock() public {
        Reclaim.Proof memory first = proofFor("129", uint32(vm.getBlockTimestamp()));
        oracle.publishRate(CCY, abi.encode(first));
        vm.warp(vm.getBlockTimestamp() + guard.tauStale + 1);
        assertTrue(gate.isStale(CCY));
        Reclaim.Proof memory next = proofFor("129", uint32(vm.getBlockTimestamp()));
        assertEq(next.signedClaim.claim.identifier, first.signedClaim.claim.identifier);
        oracle.publishRate(CCY, abi.encode(next));
        assertFalse(gate.isStale(CCY));
        assertEq(gate.currencyState(CCY).acceptedAt, vm.getBlockTimestamp());
    }

    function test_publishRate_intermediateMovesCannotBeSkipped() public {
        oracle.publishRate(CCY, abi.encode(proofFor("141.90", uint32(vm.getBlockTimestamp()))));
        vm.warp(vm.getBlockTimestamp() + 1);
        oracle.publishRate(CCY, abi.encode(proofFor("129", uint32(vm.getBlockTimestamp()))));
        assertEq(gate.currencyState(CCY).moveAccumBps, 1_910); // +10%, then -9.0909...%, rounded up.
        uint64 acceptedAt = gate.currencyState(CCY).acceptedAt;
        vm.warp(vm.getBlockTimestamp() + 1);
        oracle.publishRate(CCY, abi.encode(proofFor("141.90", uint32(vm.getBlockTimestamp()))));
        assertEq(gate.rate(CCY), genesisRate);
        assertEq(gate.currencyState(CCY).acceptedAt, acceptedAt);
        (uint256 latest,) = oracle.latestPrint(CCY);
        assertEq(latest, 141.9e18);
    }

    function test_publishRate_rejectedProofDoesNotRefreshStaleness() public {
        uint64 acceptedAt = gate.currencyState(CCY).acceptedAt;
        vm.warp(vm.getBlockTimestamp() + guard.tauStale + 1);
        vm.expectEmit(true, false, false, true, address(gate));
        emit IOracleGate.PrintRejected(CCY, DataTypes.RejectReason.DEVIATION, 193.5e18);
        oracle.publishRate(CCY, abi.encode(proofFor("193.50", uint32(vm.getBlockTimestamp()))));
        assertEq(gate.currencyState(CCY).acceptedAt, acceptedAt);
        assertTrue(gate.isStale(CCY));
    }

    function test_publishRate_rejectsReplayOldAndFutureTimestamps() public {
        Reclaim.Proof memory proof = proofFor("129", uint32(vm.getBlockTimestamp()));
        oracle.publishRate(CCY, abi.encode(proof));
        vm.expectPartialRevert(Errors.OracleZk__ProofNotNewer.selector);
        oracle.publishRate(CCY, abi.encode(proof));
        proof = proofFor("129", uint32(vm.getBlockTimestamp() - 1));
        vm.expectPartialRevert(Errors.OracleZk__ProofNotNewer.selector);
        oracle.publishRate(CCY, abi.encode(proof));
        proof = proofFor("129", uint32(vm.getBlockTimestamp() + 1));
        vm.expectRevert(Errors.OracleZk__InvalidTimestamp.selector);
        oracle.publishRate(CCY, abi.encode(proof));
        proof = proofFor("129", 0);
        vm.expectRevert(Errors.OracleZk__InvalidTimestamp.selector);
        oracle.publishRate(CCY, abi.encode(proof));
    }

    function test_publishRate_rejectsWrongProviderUrlAndExtractionRule() public {
        Reclaim.Proof memory proof = proofFor("129", uint32(vm.getBlockTimestamp()));
        proof.claimInfo.provider = "other";
        vm.expectRevert(Errors.OracleZk__WrongProofRequest.selector);
        oracle.publishRate(CCY, abi.encode(proof));
        proof = signedProof(
            "http",
            '{"url":"https://www.centralbank.go.ke.attacker.example/fx"}',
            '{"extractedParameters":{"rate":"129"}}',
            uint32(vm.getBlockTimestamp())
        );
        vm.expectRevert(Errors.OracleZk__WrongProofRequest.selector);
        oracle.publishRate(CCY, abi.encode(proof));
        proof = signedProof(
            "http",
            '{"url":"https://www.centralbank.go.ke/rates/forex-exchange-rates/","method":"GET","responseMatches":[]}',
            '{"extractedParameters":{"rate":"129"}}',
            uint32(vm.getBlockTimestamp())
        );
        vm.expectRevert(Errors.OracleZk__WrongProofRequest.selector);
        oracle.publishRate(CCY, abi.encode(proof));
    }

    /// @dev The only rate is the proof's own extractedParameters.rate; a top-level sibling is ignored.
    function test_publishRate_ignoresSiblingRateDecoyAndRejectsMissingRate() public {
        Reclaim.Proof memory proof = signedProof(
            "http", request, '{"rate":"129","extractedParameters":{"rate":"130.10"}}', uint32(vm.getBlockTimestamp())
        );
        oracle.publishRate(CCY, abi.encode(proof));
        (uint256 published,) = oracle.latestPrint(CCY);
        assertEq(published, 130.1e18);
        vm.warp(vm.getBlockTimestamp() + 1);
        proof = signedProof("http", request, '{"rate":"129"}', uint32(vm.getBlockTimestamp()));
        vm.expectRevert(Errors.OracleZk__RateNotInProof.selector);
        oracle.publishRate(CCY, abi.encode(proof));
    }

    function test_publishRate_rejectsBadSignatureAndRollsBack() public {
        Reclaim.Proof memory proof = proofFor("129", uint32(vm.getBlockTimestamp()));
        proof.signedClaim.signatures[0] = new bytes(65);
        vm.expectRevert();
        oracle.publishRate(CCY, abi.encode(proof));
        (uint256 rate, uint64 timestamp) = oracle.latestPrint(CCY);
        assertEq(rate, 0);
        assertEq(timestamp, 0);
        assertEq(gate.currencyState(CCY).acceptedPublishedAt, 0);
    }

    function test_publishRate_rejectsAlteredClaimAndDuplicateSignatures() public {
        Reclaim.Proof memory proof = proofFor("129", uint32(vm.getBlockTimestamp()));
        proof.signedClaim.claim.identifier = bytes32(uint256(1));
        vm.expectRevert(bytes("Claim identifier mismatch"));
        oracle.publishRate(CCY, abi.encode(proof));
        proof = proofFor("129", uint32(vm.getBlockTimestamp()));
        bytes memory signature = proof.signedClaim.signatures[0];
        proof.signedClaim.signatures = new bytes[](2);
        proof.signedClaim.signatures[0] = signature;
        proof.signedClaim.signatures[1] = signature;
        vm.expectRevert();
        oracle.publishRate(CCY, abi.encode(proof));
    }

    function test_publishRate_rejectsUnregisteredZeroAndOversizedRate() public {
        uint32 timestamp = uint32(vm.getBlockTimestamp());
        bytes memory proof = abi.encode(proofFor("129", timestamp));
        vm.expectPartialRevert(Errors.OracleZk__ProofRequestUnbound.selector);
        oracle.publishRate(keccak256("NGN"), proof);
        proof = abi.encode(proofFor("0", timestamp));
        vm.expectRevert(Errors.ReclaimProofUtils__MalformedRate.selector);
        oracle.publishRate(CCY, proof);
        // The first whole number above uint128 at 18 decimals.
        proof = abi.encode(proofFor("340282366920938463464", timestamp));
        vm.expectRevert(Errors.ReclaimProofUtils__MalformedRate.selector);
        oracle.publishRate(CCY, proof);
    }

    function test_publishRate_acceptsAWritingVerifier() public {
        WritingVerifier writing = new WritingVerifier();
        bytes32 id = _sourceWithVerifier(address(writing));
        oracle.publishRate(id, abi.encode(proofFor("129", uint32(vm.getBlockTimestamp()))));
        assertEq(writing.calls(), 1);
        assertEq(gate.currencyState(id).acceptedPublishedAt, vm.getBlockTimestamp());
    }

    /// @dev The deployed verifier answers `false` for a valid proof, so the answer must not decide.
    function test_publishRate_acceptsTheDeployedVerifiersFalseAnswer() public {
        bytes32 id = _sourceWithVerifier(address(new OfficialShapeVerifier(true)));
        oracle.publishRate(id, abi.encode(proofFor("129", uint32(vm.getBlockTimestamp()))));
        assertEq(gate.currencyState(id).acceptedPublishedAt, vm.getBlockTimestamp());
    }

    function test_publishRate_bubblesAVerifierRefusalAndRollsBack() public {
        bytes32 id = _sourceWithVerifier(address(new OfficialShapeVerifier(false)));
        bytes memory proof = abi.encode(proofFor("129", uint32(vm.getBlockTimestamp())));
        vm.expectRevert(bytes("Signature not appropriate"));
        oracle.publishRate(id, proof);
        (uint256 rate,) = oracle.latestPrint(id);
        assertEq(rate, 0);
        assertEq(gate.currencyState(id).acceptedPublishedAt, 0);
    }

    function test_publishRate_verifierCannotReenter() public {
        bytes32 id = _sourceWithVerifier(address(new ReentrantVerifier(oracle, CCY)));
        bytes memory proof = abi.encode(proofFor("129", uint32(vm.getBlockTimestamp())));
        vm.expectRevert(ReentrancyGuard.ReentrancyGuardReentrantCall.selector);
        oracle.publishRate(id, proof);
        (uint256 rate,) = oracle.latestPrint(id);
        assertEq(rate, 0);
        assertEq(gate.currencyState(id).acceptedPublishedAt, 0);
    }

    function test_publishRate_gas() public {
        Reclaim.Proof memory proof = proofFor("129", uint32(vm.getBlockTimestamp()));
        oracle.publishRate(CCY, abi.encode(proof));
        vm.snapshotGasLastCall("OracleZk.publishRate");
    }

    function _sourceWithVerifier(address v) internal returns (bytes32 id) {
        id = bytes32(uint256(uint160(v)));
        gate.registerCurrency(id, genesisRate, guard);
        gate.bindProofRequest(id, source(v));
    }
}
