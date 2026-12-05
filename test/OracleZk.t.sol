// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {OracleFixture} from "test/utils/OracleFixture.sol";
import {OracleZk} from "src/oracle/OracleZk.sol";
import {Addresses} from "src/utils/Addresses.sol";
import {Errors} from "src/utils/Errors.sol";
import {IOracleZk} from "src/interfaces/IOracleZk.sol";
import {IOracleGate} from "src/interfaces/IOracleGate.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Reclaim} from "@reclaim/Reclaim.sol";
import {Claims} from "@reclaim/Claims.sol";
import {StringUtils} from "@reclaim/StringUtils.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

// A verifier stand-in reports the epoch the fixture's proofs name, as the deployed verifier does.
abstract contract EpochVerifier {
    uint32 public immutable currentEpoch;

    constructor(uint32 _epoch) {
        currentEpoch = _epoch;
    }
}

// The deployed Base verifier is `nonpayable`: a verifier that writes storage must still work.
contract WritingVerifier is EpochVerifier {
    uint256 public calls;

    constructor(uint32 _epoch) EpochVerifier(_epoch) {}

    function verifyProof(Reclaim.Proof calldata) external {
        calls++;
    }
}

// The deployed Reclaim verifier's shape: `returns (bool)` but never sets it, so a valid proof
// answers `false`, and a bad proof reverts with a reason.
contract OfficialShapeVerifier is EpochVerifier {
    bool internal immutable valid;

    constructor(bool _valid, uint32 _epoch) EpochVerifier(_epoch) {
        valid = _valid;
    }

    function verifyProof(Reclaim.Proof calldata) external view returns (bool answer) {
        require(valid, "Signature not appropriate");
        return answer;
    }
}

contract ReentrantVerifier is EpochVerifier {
    OracleZk internal immutable oracle;
    bytes32 internal immutable currencyId;

    constructor(OracleZk _oracle, bytes32 _currencyId, uint32 _epoch) EpochVerifier(_epoch) {
        oracle = _oracle;
        currencyId = _currencyId;
    }

    function verifyProof(Reclaim.Proof calldata proof) external {
        oracle.publishRate(currencyId, abi.encode(proof));
    }
}

// A verifier that accepts every proof but has no epoch getter.
contract EpochlessVerifier {
    function verifyProof(Reclaim.Proof calldata) external {}
}

// A verifier that accepts every proof and can stop answering its epoch, as an upgrade gone wrong would.
contract SwitchableVerifier {
    uint32 internal immutable epoch;
    bool public broken;

    constructor(uint32 _epoch) {
        epoch = _epoch;
    }

    function setBroken(bool _broken) external {
        broken = _broken;
    }

    function currentEpoch() external view returns (uint32) {
        require(!broken, "SwitchableVerifier: broken");
        return epoch;
    }

    function verifyProof(Reclaim.Proof calldata) external {}
}

contract OracleZkTest is OracleFixture {
    uint256 internal constant REPLACEMENT_KEY = 0xB0B;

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
        DataTypes.OracleGateState memory state = gate.currencyState(CCY);
        assertEq(state.pendingRate, rate, "the gate judged the print in the same call");
        assertEq(state.pendingDeadline, vm.getBlockTimestamp() + gate.ACTIVATION_DELAY());
        assertEq(gate.rate(CCY), genesisRate, "and holds it pending");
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
        assertEq(gate.lastAcceptedPublishedAt(CCY), vm.getBlockTimestamp());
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

    /// @dev A print that waits can be replaced, and the replaced move is charged back. A move that went
    /// live stays charged, so the walk 129 -> 141.90 -> 129 -> 141.90 still meets the budget.
    function test_publishRate_intermediateMovesCannotBeSkipped() public {
        oracle.publishRate(CCY, abi.encode(proofFor("141.90", uint32(vm.getBlockTimestamp()))));
        assertEq(gate.currencyState(CCY).moveAccumBps, 1_000);
        vm.warp(vm.getBlockTimestamp() + 1);
        oracle.publishRate(CCY, abi.encode(proofFor("129", uint32(vm.getBlockTimestamp()))));
        assertEq(gate.currencyState(CCY).moveAccumBps, 0, "the superseded pending move is charged back");
        assertEq(gate.currencyState(CCY).pendingRate, 0);

        vm.warp(vm.getBlockTimestamp() + 1);
        assertTrue(publishLive(CCY, 141.9e18, uint64(vm.getBlockTimestamp())));
        assertTrue(publishLive(CCY, genesisRate, uint64(vm.getBlockTimestamp())));
        assertEq(gate.currencyState(CCY).moveAccumBps, 1_910); // +10%, then -9.0909...%, rounded up.
        uint64 acceptedAt = gate.currencyState(CCY).acceptedAt;
        vm.warp(vm.getBlockTimestamp() + 1);
        oracle.publishRate(CCY, abi.encode(proofFor("141.90", uint32(vm.getBlockTimestamp()))));
        assertEq(gate.rate(CCY), genesisRate);
        assertEq(gate.currencyState(CCY).pendingRate, 0, "the third move is refused on the budget");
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
        WritingVerifier writing = new WritingVerifier(verifier.currentEpoch());
        bytes32 id = _sourceWithVerifier(address(writing));
        oracle.publishRate(id, abi.encode(proofFor("129", uint32(vm.getBlockTimestamp()))));
        assertEq(writing.calls(), 1);
        assertEq(gate.lastAcceptedPublishedAt(id), vm.getBlockTimestamp());
    }

    /// @dev The deployed verifier answers `false` for a valid proof, so the answer must not decide.
    function test_publishRate_acceptsTheDeployedVerifiersFalseAnswer() public {
        bytes32 id = _sourceWithVerifier(address(new OfficialShapeVerifier(true, verifier.currentEpoch())));
        oracle.publishRate(id, abi.encode(proofFor("129", uint32(vm.getBlockTimestamp()))));
        assertEq(gate.lastAcceptedPublishedAt(id), vm.getBlockTimestamp());
    }

    function test_publishRate_bubblesAVerifierRefusalAndRollsBack() public {
        bytes32 id = _sourceWithVerifier(address(new OfficialShapeVerifier(false, verifier.currentEpoch())));
        bytes memory proof = abi.encode(proofFor("129", uint32(vm.getBlockTimestamp())));
        vm.expectRevert(bytes("Signature not appropriate"));
        oracle.publishRate(id, proof);
        (uint256 rate,) = oracle.latestPrint(id);
        assertEq(rate, 0);
        assertEq(gate.currencyState(id).acceptedPublishedAt, 0);
    }

    function test_publishRate_verifierCannotReenter() public {
        bytes32 id = _sourceWithVerifier(address(new ReentrantVerifier(oracle, CCY, verifier.currentEpoch())));
        bytes memory proof = abi.encode(proofFor("129", uint32(vm.getBlockTimestamp())));
        vm.expectRevert(ReentrancyGuard.ReentrancyGuardReentrantCall.selector);
        oracle.publishRate(id, proof);
        (uint256 rate,) = oracle.latestPrint(id);
        assertEq(rate, 0);
        assertEq(gate.currencyState(id).acceptedPublishedAt, 0);
    }

    /// @dev Reclaim rotates a leaked witness key out by adding an epoch. The retired key can still sign a
    /// claim that names its old epoch with a current timestamp; that claim must be refused and change nothing.
    function test_publishRate_refusesAClaimSignedForARetiredEpoch() public {
        uint32 retiredEpoch = verifier.currentEpoch();
        Reclaim.Witness[] memory witnesses = new Reclaim.Witness[](1);
        witnesses[0] = Reclaim.Witness(vm.addr(REPLACEMENT_KEY), "replacement");
        verifier.addNewEpoch(witnesses, 1);
        uint32 newEpoch = verifier.currentEpoch();
        assertEq(newEpoch, retiredEpoch + 1);

        uint32 timestamp = uint32(vm.getBlockTimestamp());
        string memory text = rateText(at(11_000));
        bytes32 stateBefore = keccak256(abi.encode(gate.currencyState(CCY)));

        bytes memory retired = abi.encode(_proofAtEpoch(text, timestamp, retiredEpoch, WITNESS_KEY));
        vm.expectRevert(abi.encodeWithSelector(Errors.OracleZk__ClaimEpochNotCurrent.selector, retiredEpoch, newEpoch));
        oracle.publishRate(CCY, retired);
        (uint256 stored, uint64 storedAt) = oracle.latestPrint(CCY);
        assertEq(stored, 0, "nothing is stored");
        assertEq(storedAt, 0, "the ordering is untouched");
        assertEq(keccak256(abi.encode(gate.currencyState(CCY))), stateBefore, "the gate state is untouched");
        assertEq(gate.rate(CCY), genesisRate, "the rate is unchanged");

        // The retired key cannot sign for the epoch that replaced it.
        vm.expectRevert(bytes("Signature not appropriate"));
        oracle.publishRate(CCY, abi.encode(_proofAtEpoch(text, timestamp, newEpoch, WITNESS_KEY)));

        // A claim the current witness signs for the current epoch publishes.
        oracle.publishRate(CCY, abi.encode(_proofAtEpoch(text, timestamp, newEpoch, REPLACEMENT_KEY)));
        (stored, storedAt) = oracle.latestPrint(CCY);
        assertEq(stored, at(11_000));
        assertEq(storedAt, timestamp);
    }

    /// @dev A claim naming epoch zero makes the verifier use its newest epoch. Zero is still not the
    /// current epoch's number, so the claim is refused.
    function test_publishRate_refusesAClaimNamingEpochZero() public {
        uint32 timestamp = uint32(vm.getBlockTimestamp());
        bytes memory proof = abi.encode(_proofAtEpoch("129", timestamp, 0, WITNESS_KEY));
        vm.expectRevert(
            abi.encodeWithSelector(Errors.OracleZk__ClaimEpochNotCurrent.selector, 0, verifier.currentEpoch())
        );
        oracle.publishRate(CCY, proof);
    }

    /// @dev A bound verifier that has no epoch getter fails closed: no proof publishes.
    function test_publishRate_failsClosedOnAVerifierWithoutAnEpoch() public {
        bytes32 id = _sourceWithVerifier(address(new EpochlessVerifier()));
        bytes memory proof = abi.encode(proofFor("129", uint32(vm.getBlockTimestamp())));
        (bool ok, bytes memory reason) = address(oracle).call(abi.encodeCall(IOracleZk.publishRate, (id, proof)));
        assertFalse(ok, "the publish must revert");
        assertEq(reason.length, 0, "the missing getter reverts with no data");
        (uint256 rate,) = oracle.latestPrint(id);
        assertEq(rate, 0);
    }

    /// @dev A stored print is served only under the epoch that signed it: once the verifier rotates, the same
    /// storage reads as no print, and no ordering or gate state changes.
    function test_latestPrint_readsAsNoPrintOnceTheEpochRotates() public {
        uint64 signedAt = uint64(vm.getBlockTimestamp());
        assertFalse(publish(CCY, at(11_500), signedAt), "out of band: stored and refused");
        (uint256 stored, uint64 storedAt) = oracle.latestPrint(CCY);
        assertEq(stored, at(11_500));
        assertEq(storedAt, signedAt);
        bytes32 stateBefore = keccak256(abi.encode(gate.currencyState(CCY)));

        _rotate();

        (uint256 rate, uint64 publishedAt) = oracle.latestPrint(CCY);
        assertEq(rate, 0, "a retired-epoch print reads as no print");
        assertEq(publishedAt, 0);
        assertEq(keccak256(abi.encode(gate.currencyState(CCY))), stateBefore, "the gate state is untouched");
    }

    /// @dev One publication under the new epoch restores the path, and the retired print is replaced.
    function test_latestPrint_servesAPrintPublishedAgainUnderTheNewEpoch() public {
        uint32 signedAt = uint32(vm.getBlockTimestamp());
        assertFalse(publish(CCY, at(11_500), signedAt));
        uint32 newEpoch = _rotate();

        vm.warp(signedAt + 1);
        uint256 honest = at(10_500);
        oracle.publishRate(CCY, abi.encode(_proofAtEpoch(rateText(honest), signedAt + 1, newEpoch, REPLACEMENT_KEY)));

        (uint256 rate, uint64 publishedAt) = oracle.latestPrint(CCY);
        assertEq(rate, honest);
        assertEq(publishedAt, signedAt + 1);
    }

    /// @dev Over any number of rotations on either side of the publication, a print is served exactly when no
    /// rotation followed it.
    function test_fuzz_latestPrint_isServedOnlyUnderTheEpochThatSignedIt(uint8 rotationsBefore, uint8 rotationsAfter)
        public
    {
        rotationsBefore = uint8(bound(rotationsBefore, 0, 3));
        rotationsAfter = uint8(bound(rotationsAfter, 0, 3));
        uint32 firstEpoch = verifier.currentEpoch();
        for (uint256 i = 0; i < rotationsBefore; i++) {
            _rotate();
        }
        uint32 epoch = verifier.currentEpoch();
        uint256 key = epoch == firstEpoch ? WITNESS_KEY : REPLACEMENT_KEY;
        uint32 signedAt = uint32(vm.getBlockTimestamp());
        oracle.publishRate(CCY, abi.encode(_proofAtEpoch(rateText(at(10_500)), signedAt, epoch, key)));
        for (uint256 i = 0; i < rotationsAfter; i++) {
            _rotate();
        }

        (uint256 rate, uint64 publishedAt) = oracle.latestPrint(CCY);
        if (rotationsAfter == 0) {
            assertEq(rate, at(10_500));
            assertEq(publishedAt, signedAt);
        } else {
            assertEq(rate, 0);
            assertEq(publishedAt, 0);
        }
    }

    /// @dev With no stored print the verifier is not read, so a currency that never published, or one bound to
    /// a verifier that has since broken, reads as no print instead of reverting.
    function test_latestPrint_readsZeroWithoutReadingTheVerifierWhenNothingIsStored() public {
        (uint256 rate, uint64 publishedAt) = oracle.latestPrint(keccak256("NGN"));
        assertEq(rate, 0);
        assertEq(publishedAt, 0);

        SwitchableVerifier switchable = new SwitchableVerifier(verifier.currentEpoch());
        bytes32 id = _sourceWithVerifier(address(switchable));
        switchable.setBroken(true);
        (rate, publishedAt) = oracle.latestPrint(id);
        assertEq(rate, 0);
        assertEq(publishedAt, 0);
    }

    /// @dev A stored print is judged against the verifier's live epoch, so a verifier that stops answering
    /// makes the read revert with its own error, and the print is served again when it answers.
    function test_latestPrint_followsTheVerifiersEpochReadWhileAPrintIsStored() public {
        SwitchableVerifier switchable = new SwitchableVerifier(verifier.currentEpoch());
        bytes32 id = _sourceWithVerifier(address(switchable));
        oracle.publishRate(id, abi.encode(proofFor("129", uint32(vm.getBlockTimestamp()))));

        switchable.setBroken(true);
        vm.expectRevert(bytes("SwitchableVerifier: broken"));
        oracle.latestPrint(id);

        switchable.setBroken(false);
        (uint256 rate,) = oracle.latestPrint(id);
        assertEq(rate, 129e18);
    }

    /// @dev A print the gate rejects is stored, but it does not order the next proof. An older proof that
    /// is newer than the last accepted print still publishes, and the gate walks to the source in two steps.
    function test_publishRate_aRejectedPrintDoesNotBlockAnOlderProof() public {
        uint32 t0 = uint32(vm.getBlockTimestamp());
        uint32 t1 = t0 + 1 hours; // the older proof: 5% above genesis
        uint32 t2 = t0 + 2 hours; // the newer proof: 12% above genesis
        uint256 rate1 = at(10_500);
        uint256 rate2 = at(11_200);
        vm.warp(t2);

        assertFalse(publish(CCY, rate2, t2), "12% print rejected against the genesis rate");
        (uint256 stored, uint64 storedAt) = oracle.latestPrint(CCY);
        assertEq(stored, rate2, "the rejected print is stored");
        assertEq(storedAt, t2);
        assertEq(gate.lastAcceptedPublishedAt(CCY), 0, "but it does not set the ordering floor");

        assertTrue(publish(CCY, rate1, t1), "the older, in-band proof still publishes");
        (stored, storedAt) = oracle.latestPrint(CCY);
        assertEq(stored, rate1, "the stored print moves back to the older proof");
        assertEq(storedAt, t1);
        activate(CCY);
        assertEq(gate.rate(CCY), rate1);

        assertTrue(publishLive(CCY, rate2, t2), "the 12% print is in band of the 5% step");
        assertEq(gate.rate(CCY), rate2, "the gate reaches the source rate");
        assertFalse(gate.isStale(CCY));
    }

    /// @dev The two-step move the gate used to freeze on: the 12% reading published before the 6% one.
    /// Both orders now reach 12% at the same time, one activation delay after each step.
    function test_publishRate_aRejectedNewerProofDoesNotStallATwoStepMove() public {
        uint32 t0 = uint32(vm.getBlockTimestamp());
        uint32 t1 = t0 + 1 hours;
        uint32 t2 = t0 + 2 hours;
        uint256 rate106 = at(10_600);
        uint256 rate112 = at(11_200);
        vm.warp(t2);
        uint256 snapshot = vm.snapshotState();

        // In signing order the 12% reading is out of band of the live rate, so it waits for the 6% step.
        assertTrue(publish(CCY, rate106, t1));
        assertFalse(publish(CCY, rate112, t2), "12% from the live rate is out of band");
        activate(CCY);
        assertEq(gate.currencyState(CCY).pendingRate, rate112, "the commit poke queued the stored 12% reading");
        activate(CCY);
        uint256 honestAt = vm.getBlockTimestamp();
        assertEq(gate.rate(CCY), rate112);

        vm.revertToState(snapshot);

        // Newest first: the 12% reading is refused, and the 6% reading still publishes after it.
        assertFalse(publish(CCY, rate112, t2));
        (,, DataTypes.RejectReason reason) = gate.poke(CCY);
        assertEq(uint8(reason), uint8(DataTypes.RejectReason.DEVIATION));
        assertTrue(publish(CCY, rate106, t1), "the 6% reading is not blocked");
        activate(CCY);
        assertTrue(publishLive(CCY, rate112, t2));
        assertEq(gate.rate(CCY), rate112, "the gate reaches the source");
        assertEq(vm.getBlockTimestamp(), honestAt, "as fast as in signing order");
    }

    /// @dev A proof older than the pending print, or as old, reverts, even though it is newer than the
    /// live rate.
    function test_publishRate_refusesAProofOlderThanThePendingPrint() public {
        uint32 t0 = uint32(vm.getBlockTimestamp());
        vm.warp(t0 + 10);
        assertTrue(publish(CCY, at(10_500), t0 + 5));
        bytes memory older = abi.encode(proofFor(rateText(at(10_200)), t0 + 4));
        vm.expectRevert(abi.encodeWithSelector(Errors.OracleZk__ProofNotNewer.selector, t0 + 4, t0 + 5));
        oracle.publishRate(CCY, older);
        bytes memory same = abi.encode(proofFor(rateText(at(10_200)), t0 + 5));
        vm.expectRevert(abi.encodeWithSelector(Errors.OracleZk__ProofNotNewer.selector, t0 + 5, t0 + 5));
        oracle.publishRate(CCY, same);
        assertTrue(publish(CCY, at(10_200), t0 + 6), "a newer proof replaces it");
    }

    function test_registerProofRequest_deletesTheStoredPrint() public {
        assertFalse(publish(CCY, at(11_500), uint64(vm.getBlockTimestamp())));
        (uint256 stored,) = oracle.latestPrint(CCY);
        assertEq(stored, at(11_500));
        gate.bindProofRequest(CCY, source(address(verifier)));
        (uint256 rate, uint64 publishedAt) = oracle.latestPrint(CCY);
        assertEq(rate, 0);
        assertEq(publishedAt, 0);
    }

    function test_publishRate_gas() public {
        Reclaim.Proof memory proof = proofFor("129", uint32(vm.getBlockTimestamp()));
        oracle.publishRate(CCY, abi.encode(proof));
        vm.snapshotGasLastCall("OracleZk.publishRate");
    }

    /// @dev A proof of the bound request signed by `key`, naming `epoch`.
    function _proofAtEpoch(string memory rate, uint32 timestamp, uint32 epoch, uint256 key)
        internal
        view
        returns (Reclaim.Proof memory proof)
    {
        proof = proofFor(rate, timestamp);
        proof.signedClaim.claim.epoch = epoch;
        bytes memory content = Claims.serialise(proof.signedClaim.claim);
        bytes32 digest = keccak256(
            abi.encodePacked("\x19Ethereum Signed Message:\n", StringUtils.uint2str(content.length), content)
        );
        (uint8 v, bytes32 r, bytes32 sig) = vm.sign(key, digest);
        proof.signedClaim.signatures[0] = abi.encodePacked(r, sig, v);
    }

    /// @dev Rotates the verifier to a fresh epoch whose witness is `REPLACEMENT_KEY`.
    function _rotate() internal returns (uint32 newEpoch) {
        Reclaim.Witness[] memory witnesses = new Reclaim.Witness[](1);
        witnesses[0] = Reclaim.Witness(vm.addr(REPLACEMENT_KEY), "replacement");
        verifier.addNewEpoch(witnesses, 1);
        return verifier.currentEpoch();
    }

    function _sourceWithVerifier(address v) internal returns (bytes32 id) {
        id = bytes32(uint256(uint160(v)));
        gate.registerCurrency(id, genesisRate, guard);
        gate.bindProofRequest(id, source(v));
    }
}

/// @notice Reads the epoch getter OracleZk relies on from the deployed Base verifier.
contract OracleZkBaseVerifierTest is Test {
    function setUp() public {
        vm.createSelectFork(vm.envString("RPC_BASE"), Addresses.FORK_BLOCK);
    }

    function test_fork_theBaseVerifierReportsItsCurrentEpoch() public {
        Reclaim deployed = Reclaim(Addresses.RECLAIM_VERIFIER);
        uint32 epoch = deployed.currentEpoch();
        assertGt(epoch, 0, "the verifier has an epoch");
        Reclaim.Epoch memory current = deployed.fetchEpoch(epoch);
        assertEq(current.id, epoch, "the current epoch is stored under its number");
        assertEq(deployed.fetchEpoch(0).id, epoch, "epoch zero resolves to the newest epoch");
        assertGt(current.witnesses.length, 0, "the current epoch has witnesses");
        emit log_named_uint("currentEpoch", epoch);
        emit log_named_uint("witnesses", current.witnesses.length);
        emit log_named_uint("minimumWitnessesForClaimCreation", current.minimumWitnessesForClaimCreation);
    }
}
