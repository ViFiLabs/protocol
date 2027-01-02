// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {OracleFixture} from "test/utils/OracleFixture.sol";
import {DateText} from "test/utils/DateText.sol";
import {OracleZk} from "src/oracle/OracleZk.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {Errors} from "src/utils/Errors.sol";
import {IOracleZk} from "src/interfaces/IOracleZk.sol";
import {IOracleGate} from "src/interfaces/IOracleGate.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {ReclaimProofUtils} from "src/lib/ReclaimProofUtils.sol";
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
        emit RatePublished(
            CCY, 129.35e18, uint64(vm.getBlockTimestamp()), vm.getBlockTimestamp() / 1 days * 1 days, address(this)
        );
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
        assertTrue(next.signedClaim.claim.identifier != first.signedClaim.claim.identifier, "a new date is a new claim");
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
            proofContext("129", DateText.format(vm.getBlockTimestamp())),
            uint32(vm.getBlockTimestamp())
        );
        vm.expectRevert(Errors.OracleZk__WrongProofRequest.selector);
        oracle.publishRate(CCY, abi.encode(proof));
        proof = signedProof(
            "http",
            '{"url":"https://www.centralbank.go.ke/rates/forex-exchange-rates/","method":"GET","responseMatches":[]}',
            proofContext("129", DateText.format(vm.getBlockTimestamp())),
            uint32(vm.getBlockTimestamp())
        );
        vm.expectRevert(Errors.OracleZk__WrongProofRequest.selector);
        oracle.publishRate(CCY, abi.encode(proof));
    }

    /// @dev The Curator binds the hash of a request that names a look-alike host, with the bank's prefix still
    /// trusted. A witness-signed proof of that exact request is refused on its URL and stores nothing.
    function test_publishRate_refusesTheBoundRequestWhoseUrlIsOutsideThePrefix() public {
        string memory lookAlike = '{"url":"https://www.centralbank.go.ke.attacker.example/fx","method":"GET"}';
        DataTypes.RateProofRequestParams memory src = source(address(verifier));
        src.parametersHash = keccak256(bytes(lookAlike));
        gate.bindProofRequest(CCY, src);

        bytes memory proof = abi.encode(
            signedProof(
                "http",
                lookAlike,
                proofContext("141.90", DateText.format(vm.getBlockTimestamp())),
                uint32(vm.getBlockTimestamp())
            )
        );
        vm.expectRevert(Errors.OracleZk__WrongProofRequest.selector);
        oracle.publishRate(CCY, proof);

        (uint256 rate, uint64 publishedAt) = oracle.latestPrint(CCY);
        assertEq(rate, 0, "nothing was stored");
        assertEq(publishedAt, 0);
        assertEq(gate.rate(CCY), genesisRate, "the live rate did not move");
        assertEq(gate.currencyState(CCY).pendingRate, 0, "and nothing waits");
    }

    /// @dev The only rate is the proof's own extractedParameters.rate; a top-level sibling is ignored.
    function test_publishRate_ignoresSiblingRateDecoyAndRejectsMissingRate() public {
        Reclaim.Proof memory proof = signedProof(
            "http",
            request,
            string.concat(
                '{"rate":"129","extractedParameters":{"rate":"130.10","date":"',
                DateText.format(vm.getBlockTimestamp()),
                '"}}'
            ),
            uint32(vm.getBlockTimestamp())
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
        vm.expectRevert(bytes4(keccak256("ECDSAInvalidSignature()")));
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
        // One witness is expected, so a second signature fails the count check before the duplicate check runs
        vm.expectRevert(bytes("Number of signatures not equal to number of witnesses"));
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

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                   Source observation date                  */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function _withContext(string memory context, uint256 timestamp) internal view returns (bytes memory) {
        return abi.encode(signedProof("http", request, context, uint32(timestamp)));
    }

    function test_publishRate_refusesAProofWithoutAnObservationDate() public {
        uint256 timestamp = vm.getBlockTimestamp();
        vm.expectRevert(DATE_NOT_IN_PROOF);
        oracle.publishRate(CCY, _withContext('{"extractedParameters":{"rate":"129"}}', timestamp));
        // A date that is not a string reads as missing, and so does an empty one.
        vm.expectRevert(DATE_NOT_IN_PROOF);
        oracle.publishRate(CCY, _withContext('{"extractedParameters":{"rate":"129","date":20261204}}', timestamp));
        vm.expectRevert(DATE_NOT_IN_PROOF);
        oracle.publishRate(CCY, _withContext('{"extractedParameters":{"rate":"129","date":""}}', timestamp));
        // A date outside extractedParameters is not the proof's.
        vm.expectRevert(DATE_NOT_IN_PROOF);
        oracle.publishRate(
            CCY, _withContext('{"date":"December-04-2026","extractedParameters":{"rate":"129"}}', timestamp)
        );
        (uint256 rate,) = oracle.latestPrint(CCY);
        assertEq(rate, 0, "nothing was stored");
        assertEq(gate.currencyState(CCY).acceptedAt, timestamp);
    }

    function test_publishRate_refusesAnUnreadableObservationDate() public {
        string[6] memory bad = [
            "2026-12-04", "Dec-04-2026", "December-4-2026", "December-04-2026 ", "February-30-2024", "december-04-2026"
        ];
        for (uint256 i = 0; i < bad.length; i++) {
            vm.expectRevert(MALFORMED_DATE);
            oracle.publishRate(CCY, abi.encode(proofForDate("129", bad[i], uint32(vm.getBlockTimestamp()))));
        }
    }

    function test_publishRate_refusesAnObservationAfterTheClaim() public {
        uint256 timestamp = vm.getBlockTimestamp();
        uint256 tomorrow = (timestamp / 1 days + 1) * 1 days;
        vm.expectRevert(abi.encodeWithSelector(OBSERVATION_AFTER_CLAIM, tomorrow, timestamp));
        oracle.publishRate(CCY, abi.encode(proofForDate("129", DateText.format(tomorrow), uint32(timestamp))));
    }

    /// @dev A claim signed in the first second of a day may carry that day's date.
    function test_publishRate_acceptsAnObservationAtTheClaimsOwnFirstSecond() public {
        uint256 midnight = (vm.getBlockTimestamp() / 1 days + 1) * 1 days;
        vm.warp(midnight);
        oracle.publishRate(CCY, abi.encode(proofFor("129", uint32(midnight))));
        assertEq(gate.lastAcceptedPublishedAt(CCY), midnight);
    }

    /// @dev The limit counts from 00:00 UTC of the observation date to this block, and is inclusive.
    function test_publishRate_refusesAnObservationOlderThanTheLimit() public {
        uint256 limit = SOURCE_AGE_LIMIT;
        uint256 observed = vm.getBlockTimestamp() / 1 days * 1 days;
        string memory date = DateText.format(observed);

        vm.warp(observed + limit);
        oracle.publishRate(CCY, abi.encode(proofForDate("129", date, uint32(observed + limit))));
        assertEq(gate.lastAcceptedPublishedAt(CCY), observed + limit, "the limit itself is accepted");

        vm.warp(observed + limit + 1);
        bytes memory late = abi.encode(proofForDate("129", date, uint32(observed + limit + 1)));
        vm.expectRevert(abi.encodeWithSelector(SOURCE_TOO_OLD, observed, observed + 1));
        oracle.publishRate(CCY, late);
        assertEq(gate.lastAcceptedPublishedAt(CCY), observed + limit, "a refused proof changes nothing");
    }

    function test_fuzz_publishRate_gatesOnTheObservationAge(uint256 daysAgo, uint256 secondsIntoDay) public {
        daysAgo = bound(daysAgo, 0, 20);
        secondsIntoDay = bound(secondsIntoDay, 0, 1 days - 1);
        uint256 today = vm.getBlockTimestamp() / 1 days + 1;
        uint256 observed = (today - daysAgo) * 1 days;
        uint256 current = today * 1 days + secondsIntoDay;
        vm.warp(current);
        bytes memory proof = abi.encode(proofForDate("129", DateText.format(observed), uint32(current)));
        uint256 limit = SOURCE_AGE_LIMIT;
        if (current - observed > limit) {
            vm.expectRevert(abi.encodeWithSelector(SOURCE_TOO_OLD, observed, current - limit));
            oracle.publishRate(CCY, proof);
            assertEq(gate.lastAcceptedPublishedAt(CCY), 0);
        } else {
            oracle.publishRate(CCY, proof);
            assertEq(gate.lastAcceptedPublishedAt(CCY), current);
        }
    }

    /// @dev The age counts to the publishing block, not to the claim: a claim signed on time and carried to the
    /// chain after the limit has passed is refused.
    function test_publishRate_measuresTheAgeAtThePublishingBlock() public {
        uint256 observed = vm.getBlockTimestamp() / 1 days * 1 days;
        string memory date = DateText.format(observed);
        uint256 claimedAt = observed + SOURCE_AGE_LIMIT - 1 hours;
        bytes memory proof = abi.encode(proofForDate("129", date, uint32(claimedAt)));
        vm.warp(claimedAt + 2 hours);
        vm.expectRevert(abi.encodeWithSelector(SOURCE_TOO_OLD, observed, observed + 1 hours));
        oracle.publishRate(CCY, proof);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                  Per-currency date policy                  */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/
    bytes4 internal constant SOURCE_AGE_OUT_OF_RANGE = bytes4(keccak256("OracleZk__SourceAgeOutOfRange(uint64)"));
    uint64 internal constant AGE_CAP = 14 days;
    uint64 internal constant AGE_FLOOR = 1 days;

    function _bind(bytes32 id, DataTypes.SourceDateFormat format, uint64 age) internal {
        gate.bindProofRequest(
            id, DataTypes.RateProofRequestParams(address(verifier), format, age, url, keccak256(bytes(request)))
        );
    }

    function test_registerProofRequest_storesTheDateFormatAndAge() public {
        (DataTypes.SourceDateFormat format, uint64 age) = oracle.sourceDatePolicy(CCY);
        assertEq(uint8(format), uint8(DataTypes.SourceDateFormat.MonthNameDayYear));
        assertEq(age, SOURCE_AGE_LIMIT);

        vm.expectEmit(true, true, false, true, address(oracle));
        emit IOracleZk.ProofRequestBound(
            CCY, address(verifier), url, keccak256(bytes(request)), DataTypes.SourceDateFormat.IsoDate, 3 days
        );
        _bind(CCY, DataTypes.SourceDateFormat.IsoDate, 3 days);
        (format, age) = oracle.sourceDatePolicy(CCY);
        assertEq(uint8(format), uint8(DataTypes.SourceDateFormat.IsoDate));
        assertEq(age, 3 days);

        (format, age) = oracle.sourceDatePolicy(keccak256("UNBOUND"));
        assertEq(age, 0, "an unbound currency has no age");
    }

    function test_registerProofRequest_refusesAnAgeOutsideTheRange() public {
        assertEq(oracle.MAX_SOURCE_AGE_LIMIT(), AGE_CAP);
        assertEq(oracle.MIN_SOURCE_AGE(), AGE_FLOOR);
        assertEq(gate.TAU_STALE_MAX(), AGE_CAP, "the cap is the gate's longest tauStale");
        // 7 stands for an age written in days instead of seconds
        uint64[5] memory bad = [uint64(0), 7, AGE_FLOOR - 1, AGE_CAP + 1, type(uint64).max];
        for (uint256 i = 0; i < bad.length; i++) {
            vm.expectRevert(abi.encodeWithSelector(SOURCE_AGE_OUT_OF_RANGE, bad[i]));
            _bind(CCY, DataTypes.SourceDateFormat.IsoDate, bad[i]);
        }
        _bind(CCY, DataTypes.SourceDateFormat.IsoDate, AGE_FLOOR);
        (, uint64 age) = oracle.sourceDatePolicy(CCY);
        assertEq(age, AGE_FLOOR);
        _bind(CCY, DataTypes.SourceDateFormat.MonthNameDayYear, AGE_CAP);
        (, age) = oracle.sourceDatePolicy(CCY);
        assertEq(age, AGE_CAP);
    }

    function test_fuzz_registerProofRequest_acceptsExactlyTheAgesInRange(uint64 age) public {
        bool inRange = age >= AGE_FLOOR && age <= AGE_CAP;
        if (!inRange) vm.expectRevert(abi.encodeWithSelector(SOURCE_AGE_OUT_OF_RANGE, age));
        _bind(CCY, DataTypes.SourceDateFormat.IsoDate, age);
        if (inRange) {
            (, uint64 stored) = oracle.sourceDatePolicy(CCY);
            assertEq(stored, age);
        }
    }

    /// @dev The date format is an enum, so a value past the last format is refused when the call is decoded.
    function test_registerProofRequest_refusesAnUnknownDateFormat() public {
        bytes memory data = abi.encodeCall(
            gate.bindProofRequest,
            (
                CCY,
                DataTypes.RateProofRequestParams(
                    address(verifier), DataTypes.SourceDateFormat.IsoDate, 1 days, url, bytes32(uint256(1))
                )
            )
        );
        // selector, currency, offset of the request, then the verifier word and the format word
        uint256 formatWord = 4 + 32 + 32 + 32;
        assembly ("memory-safe") {
            mstore(add(add(data, 32), formatWord), 2)
        }
        (bool ok, bytes memory reason) = address(gate).call(data);
        assertFalse(ok);
        assertEq(reason.length, 0, "the decoder refuses it before any check");
    }

    /// @dev Two currencies on one oracle each judge a source record by their own age.
    function test_publishRate_eachCurrencyUsesItsOwnAge() public {
        bytes32 other = keccak256("OTHER");
        gate.registerCurrency(other, genesisRate, guard);
        _bind(CCY, DataTypes.SourceDateFormat.MonthNameDayYear, 2 days);
        _bind(other, DataTypes.SourceDateFormat.MonthNameDayYear, 10 days);
        uint256 t = vm.getBlockTimestamp();
        uint256 observed = (t / 1 days - 5) * 1 days;
        bytes memory proof = abi.encode(proofForDate("129", DateText.format(observed), uint32(t)));

        vm.expectRevert(abi.encodeWithSelector(SOURCE_TOO_OLD, observed, t - 2 days));
        oracle.publishRate(CCY, proof);
        oracle.publishRate(other, proof);
        assertEq(gate.lastAcceptedPublishedAt(other), t);
        assertEq(gate.lastAcceptedPublishedAt(CCY), 0);
    }

    /// @dev A source that writes ISO dates: the date alone, with a T and a time, or with a space and a time.
    function test_publishRate_readsTheIsoDateShapes() public {
        _bind(CCY, DataTypes.SourceDateFormat.IsoDate, 7 days);
        uint256 t = vm.getBlockTimestamp();
        uint256 today = t / 1 days * 1 days;
        string memory day = DateText.formatIso(t);
        string[3] memory shapes = [day, string.concat(day, "T00:00:00.000"), string.concat(day, " 13:09:23.81406")];
        for (uint256 i = 0; i < shapes.length; i++) {
            vm.warp(t + i);
            vm.expectEmit(true, false, false, true, address(oracle));
            emit RatePublished(CCY, 129e18, uint64(t + i), today, address(this));
            oracle.publishRate(CCY, abi.encode(proofForDate("129", shapes[i], uint32(t + i))));
        }
    }

    function test_publishRate_isoCurrencyRefusesMonthNameText() public {
        _bind(CCY, DataTypes.SourceDateFormat.IsoDate, 7 days);
        uint256 t = vm.getBlockTimestamp();
        vm.expectRevert(MALFORMED_DATE);
        oracle.publishRate(CCY, abi.encode(proofForDate("129", DateText.format(t), uint32(t))));
    }

    function test_publishRate_monthNameCurrencyRefusesIsoText() public {
        uint256 t = vm.getBlockTimestamp();
        vm.expectRevert(MALFORMED_DATE);
        oracle.publishRate(CCY, abi.encode(proofForDate("129", DateText.formatIso(t), uint32(t))));
    }

    /// @dev The age an ISO currency carries is the age its stored print ages out by.
    function test_latestPrint_agesOutByTheCurrencysOwnAge() public {
        _bind(CCY, DataTypes.SourceDateFormat.IsoDate, 3 days);
        uint256 t = vm.getBlockTimestamp();
        uint256 observed = (t / 1 days - 2) * 1 days;
        oracle.publishRate(CCY, abi.encode(proofForDate("193.50", DateText.formatIso(observed), uint32(t))));
        assertEq(gate.currencyState(CCY).pendingRate, 0, "the gate rejected it: 50% above the live rate");
        vm.warp(observed + 3 days);
        (uint256 rate,) = oracle.latestPrint(CCY);
        assertEq(rate, 193.5e18);
        vm.warp(observed + 3 days + 1);
        (rate,) = oracle.latestPrint(CCY);
        assertEq(rate, 0);
    }

    /// @dev A claim signed at 23:00 UTC and published at 01:00 UTC the next day, carrying the next day's date:
    /// the date is after the claim, so it is refused even though it is before the publishing block.
    function test_publishRate_refusesADateAfterTheClaimThatIsBeforeTheBlock() public {
        uint256 nextMidnight = (vm.getBlockTimestamp() / 1 days + 1) * 1 days;
        uint256 claimedAt = nextMidnight - 1 hours;
        vm.warp(nextMidnight + 1 hours);
        bytes memory proof = abi.encode(proofForDate("129", DateText.format(nextMidnight), uint32(claimedAt)));
        vm.expectRevert(abi.encodeWithSelector(OBSERVATION_AFTER_CLAIM, nextMidnight, claimedAt));
        oracle.publishRate(CCY, proof);
    }

    /// @dev An honest proof signed at 00:30 in a UTC+1 zone, carrying that zone's date, is refused until
    /// 00:00 UTC; the same moment with the previous date passes.
    function test_publishRate_aDateOfAZoneAheadOfUtcWaitsForUtcMidnight() public {
        uint256 utcMidnight = (vm.getBlockTimestamp() / 1 days + 1) * 1 days;
        uint256 signedAt = utcMidnight - 30 minutes;
        vm.warp(signedAt);
        string memory zoneDate = DateText.format(utcMidnight);
        vm.expectRevert(abi.encodeWithSelector(OBSERVATION_AFTER_CLAIM, utcMidnight, signedAt));
        oracle.publishRate(CCY, abi.encode(proofForDate("129", zoneDate, uint32(signedAt))));
        oracle.publishRate(CCY, abi.encode(proofForDate("129", DateText.format(signedAt), uint32(signedAt))));
        assertEq(gate.lastAcceptedPublishedAt(CCY), signedAt);
        vm.warp(utcMidnight);
        oracle.publishRate(CCY, abi.encode(proofForDate("129", zoneDate, uint32(utcMidnight))));
        assertEq(gate.lastAcceptedPublishedAt(CCY), utcMidnight);
    }

    /// @dev A stored print ages out by its source date, not by its claim time: the record is three days old
    /// though the claim is fresh.
    function test_latestPrint_agesOutByTheSourceDateNotTheClaim() public {
        uint256 t = vm.getBlockTimestamp();
        uint256 observed = (t / 1 days - 3) * 1 days;
        oracle.publishRate(CCY, abi.encode(proofForDate("193.50", DateText.format(observed), uint32(t))));
        assertEq(gate.currencyState(CCY).pendingRate, 0, "the gate rejected it, so it stays stored");
        vm.warp(observed + SOURCE_AGE_LIMIT + 1);
        (uint256 rate,) = oracle.latestPrint(CCY);
        assertEq(rate, 0, "aged out by its date, though its claim is younger");
    }

    /// @dev A rejected print stored at the age limit reads as no print one second later, and the next honest
    /// proof with a fresh date restores the path.
    function test_publishRate_aFreshProofReplacesAnAgedOutPrint() public {
        uint256 observed = vm.getBlockTimestamp() / 1 days * 1 days;
        vm.warp(observed + SOURCE_AGE_LIMIT);
        oracle.publishRate(
            CCY, abi.encode(proofForDate("193.50", DateText.format(observed), uint32(observed + SOURCE_AGE_LIMIT)))
        );
        (uint256 rate,) = oracle.latestPrint(CCY);
        assertEq(rate, 193.5e18);
        vm.warp(observed + SOURCE_AGE_LIMIT + 1);
        (rate,) = oracle.latestPrint(CCY);
        assertEq(rate, 0, "aged out");
        (bool accepted,, DataTypes.RejectReason reason) = gate.poke(CCY);
        assertFalse(accepted);
        assertEq(uint8(reason), uint8(DataTypes.RejectReason.NO_PRINT));
        uint256 t = vm.getBlockTimestamp();
        oracle.publishRate(CCY, abi.encode(proofForDate("129", DateText.format(t), uint32(t))));
        assertEq(gate.lastAcceptedPublishedAt(CCY), t);
    }

    /// @dev A stored print the gate rejected is judged again by a later poke, so it reads as no print once
    /// its source observation has aged past the limit, as it does once its epoch is retired.
    function test_latestPrint_readsAsNoPrintOnceTheObservationAgesOut() public {
        uint256 limit = SOURCE_AGE_LIMIT;
        uint256 observed = vm.getBlockTimestamp() / 1 days * 1 days;
        oracle.publishRate(
            CCY, abi.encode(proofForDate("193.50", DateText.format(observed), uint32(vm.getBlockTimestamp())))
        );
        assertEq(gate.currencyState(CCY).pendingRate, 0, "the gate rejected it: 50% above the live rate");

        vm.warp(observed + limit);
        (uint256 rate, uint64 publishedAt) = oracle.latestPrint(CCY);
        assertEq(rate, 193.5e18);
        assertEq(publishedAt, 1_700_000_000);

        vm.warp(observed + limit + 1);
        (rate, publishedAt) = oracle.latestPrint(CCY);
        assertEq(rate, 0);
        assertEq(publishedAt, 0);
        (bool accepted,, DataTypes.RejectReason reason) = gate.poke(CCY);
        assertFalse(accepted);
        assertEq(uint8(reason), uint8(DataTypes.RejectReason.NO_PRINT));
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
        vm.createSelectFork("base", Addresses.FORK_BLOCK);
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

/// @notice OracleZk against the Central Bank of Nigeria's request in `config/ngn.config.toml` and its response.
/// @dev `test/fixtures/cbn_nfem_rates_graph.json` is the bank's live response as fetched on 2026-12-07
/// from the request's URL, and `test/fixtures/cbn_nfem_dates.txt` is every distinct rate date of the
/// bank's full history endpoint on that day (2024-12-02 to 2026-12-04). The request's regex is run
/// over the response by a regex engine outside the EVM, and its captures become the proof's
/// extractedParameters, as the attestor builds them.
contract OracleZkNgnRequestTest is OracleFixture {
    string internal constant RESPONSE_PATH = "test/fixtures/cbn_nfem_rates_graph.json";
    string internal constant DATES_PATH = "test/fixtures/cbn_nfem_dates.txt";
    uint256 internal constant DEC_04_2026 = 1_796_342_400;

    function configPath() internal pure override returns (string memory) {
        return "config/ngn.config.toml";
    }

    function setUp() public {
        deployOracle();
    }

    function test_request_capturesTheRateAndDateOfTheLastRecord() public {
        (string memory rate, string memory date) = _extract(string(vm.ffi(_cat(RESPONSE_PATH))));
        assertEq(rate, "1385.5655");
        assertEq(date, "December-04-2026");
    }

    /// @dev The fixture binds the shipped file's own date format and age.
    function test_request_bindsTheShippedDateFormatAndAge() public view {
        (DataTypes.SourceDateFormat format, uint64 age) = oracle.sourceDatePolicy(CCY);
        assertEq(uint8(format), uint8(DataTypes.SourceDateFormat.MonthNameDayYear));
        assertEq(age, 8 days);
    }

    /// @dev One hash covers every day: only the captured values change with the day.
    function test_request_hashDoesNotDependOnTheDate() public view {
        (,, bytes32 hash) = oracle.proofRequests(CCY);
        assertEq(hash, keccak256(bytes(request)));
        assertEq(vm.indexOf(request, "2026"), type(uint256).max, "no date is written into the request");
        assertEq(vm.indexOf(request, "December"), type(uint256).max);
    }

    /// @dev A record without the date next to the rate, or a response that is not an array of records,
    /// gives no capture.
    function test_request_capturesNothingFromAShapeItDoesNotKnow() public {
        string memory moved =
            '[{"closingrate":"1364.0000","weightedAvgRate":"1358.3385","ratedate":"November-11-2026"}]';
        (string memory rate, string memory date) = _extract(moved);
        assertEq(rate, "");
        assertEq(date, "");
        (rate, date) = _extract('{"weightedAvgRate":"1358.3385","ratedate":"November-11-2026"}');
        assertEq(rate, "");
        assertEq(date, "");
    }

    /// @dev Monday morning, before the bank has published Monday's rate: the response still ends on Friday.
    function test_publishRate_recordedResponseOverTheWeekend() public {
        uint256 monday = DEC_04_2026 + 3 days + 8 hours;
        vm.warp(monday);
        (string memory rate, string memory date) = _extract(string(vm.ffi(_cat(RESPONSE_PATH))));
        vm.expectEmit(true, false, false, true, address(oracle));
        emit RatePublished(CCY, 1385.5655e18, uint64(monday), DEC_04_2026, address(this));
        oracle.publishRate(CCY, abi.encode(proofForDate(rate, date, uint32(monday))));
        assertEq(gate.currencyState(CCY).pendingRate, 1385.5655e18);
    }

    /// @dev The bank's Easter weekend of 2026: the record of Thursday 2 April stands until Tuesday 7 April.
    function test_publishRate_easterGapPasses() public {
        uint256 tuesdayMorning = 1_775_520_000 + 6 hours;
        vm.warp(tuesdayMorning);
        (string memory rate, string memory date) = _extract(_response("April-02-2026", "1385.5655"));
        assertEq(date, "April-02-2026");
        oracle.publishRate(CCY, abi.encode(proofForDate(rate, date, uint32(tuesdayMorning))));
        assertEq(gate.currencyState(CCY).pendingRate, 1385.5655e18);
    }

    /// @dev A source that has stopped: the proof is fresh by claim time and the record is past the age limit.
    function test_publishRate_aStalledSourceIsRefused() public {
        uint256 stalled = DEC_04_2026 + SOURCE_AGE_LIMIT + 12 hours;
        vm.warp(stalled);
        (string memory rate, string memory date) = _extract(string(vm.ffi(_cat(RESPONSE_PATH))));
        vm.expectRevert(abi.encodeWithSelector(SOURCE_TOO_OLD, DEC_04_2026, stalled - SOURCE_AGE_LIMIT));
        oracle.publishRate(CCY, abi.encode(proofForDate(rate, date, uint32(stalled))));
    }

    /// @dev Every pair of consecutive dates in two years of the bank's history; each line of the file is a
    /// date and its 00:00 UTC time from Python's calendar. The longest gap is five
    /// days. The proof that still carries the earlier date, signed in the last second before the day of the
    /// next date ends (a full day of publication lag), passes for every gap of four days or more.
    function test_publishRate_everyGapInTheBanksHistoryPasses() public {
        string[] memory dates = vm.split(string(vm.ffi(_cat(DATES_PATH))), "\n");
        uint256 count = dates.length;
        assertEq(count, 498);
        uint256 longest;
        uint256 checked;
        for (uint256 i = 1; i < count; i++) {
            string[] memory before = vm.split(dates[i - 1], " ");
            uint256 previous = vm.parseUint(before[1]);
            uint256 next = vm.parseUint(vm.split(dates[i], " ")[1]);
            assertGt(next, previous, "dates ascend");
            uint256 gap = next - previous;
            if (gap > longest) longest = gap;
            if (gap < 4 days) continue;
            uint256 lastSecond = next + 1 days - 1;
            vm.warp(lastSecond);
            oracle.publishRate(CCY, abi.encode(proofForDate("1385.5655", before[0], uint32(lastSecond))));
            assertEq(gate.lastAcceptedPublishedAt(CCY), lastSecond);
            checked++;
        }
        assertEq(longest, 5 days, "the longest gap in the history");
        assertEq(checked, 9, "gaps of four and five days");
        assertGe(SOURCE_AGE_LIMIT, longest + 1 days, "the limit covers the longest gap and a day of lag");
    }

    function _cat(string memory path) internal pure returns (string[] memory command) {
        command = new string[](2);
        command[0] = "cat";
        command[1] = path;
    }

    /// @dev Python's regex engine runs the request's pattern over the response, as the attestor's does.
    function _extract(string memory response) internal returns (string memory rate, string memory date) {
        string[] memory command = new string[](6);
        command[0] = "python3";
        command[1] = "-I";
        command[2] = "-c";
        command[3] =
            "import re,sys,json;m=re.search(sys.argv[1].replace('(?<','(?P<'),sys.argv[2]);print(json.dumps(m.groupdict() if m else {'rate':'','date':''}))";
        command[4] = vm.parseJsonString(request, ".responseMatches[0].value");
        command[5] = response;
        string memory out = string(vm.ffi(command));
        rate = vm.parseJsonString(out, ".rate");
        date = vm.parseJsonString(out, ".date");
    }

    /// @dev A response in the bank's shape: an array of records, each with the date before the rate.
    function _response(string memory date, string memory rate) internal pure returns (string memory) {
        return string.concat(
            '[{"id":1,"closingrate":"1364.0000","ratedate":"November-11-2026","highestrate":"1365.0000","lowestrate":"1352.7500","weightedAvgRate":"1358.3385","simpleAvgRate":"1359.2454","noOfDeals":"256"},',
            '{"id":2,"closingrate":"1391.0000","ratedate":"',
            date,
            '","highestrate":"1392.0000","lowestrate":"1380.0000","weightedAvgRate":"',
            rate,
            '","simpleAvgRate":"1388.3337","noOfDeals":"0","noOfDeals_InterBank":"142","nfeM_Total_Turnover":"0.0000","interBank_Total_Turnover":"325012839.3600"}]'
        );
    }
}

/// @notice OracleZk against the request in a currency's config file and a recorded response of its source.
/// @dev Each fixture is the source's live response as fetched on 2026-12-07 from the request's URL. The
/// request's regex is run over the response by a regex engine outside the EVM, its captures become the
/// proof's extractedParameters as the attestor builds them, and the oracle's own readers turn them into
/// the published rate and observation date.
abstract contract OracleZkRecordedResponseTest is OracleFixture {
    function responsePath() internal pure virtual returns (string memory);
    function expectedRateText() internal pure virtual returns (string memory);
    function expectedDateText() internal pure virtual returns (string memory);
    function expectedRate() internal pure virtual returns (uint256);
    function expectedObservedAt() internal pure virtual returns (uint256);
    function expectedFormat() internal pure virtual returns (DataTypes.SourceDateFormat);
    function expectedAge() internal pure virtual returns (uint64);

    function setUp() public {
        deployOracle();
    }

    function test_recorded_requestCapturesTheRateAndDateOfTheResponse() public {
        (string memory rate, string memory date) = _extract(_response());
        assertEq(rate, expectedRateText());
        assertEq(date, expectedDateText());
    }

    function test_recorded_oracleReadsTheExactRateAndDate() public {
        (string memory rate, string memory date) = _extract(_response());
        assertEq(ReclaimProofUtils.parseRate(rate), expectedRate());
        assertEq(ReclaimProofUtils.parseDate(date, expectedFormat()), expectedObservedAt());
    }

    function test_recorded_bindsTheShippedDateFormatAndAge() public view {
        (DataTypes.SourceDateFormat format, uint64 age) = oracle.sourceDatePolicy(CCY);
        assertEq(uint8(format), uint8(expectedFormat()));
        assertEq(age, expectedAge());
    }

    /// @dev The recorded response signed on the day of its observation publishes the exact rate and date.
    function test_recorded_publishRateEmitsTheExactRateAndDate() public {
        uint256 claimTime = expectedObservedAt() + 12 hours;
        vm.warp(claimTime);
        (string memory rate, string memory date) = _extract(_response());
        vm.expectEmit(true, false, false, true, address(oracle));
        emit RatePublished(CCY, expectedRate(), uint64(claimTime), expectedObservedAt(), address(this));
        oracle.publishRate(CCY, abi.encode(proofForDate(rate, date, uint32(claimTime))));
    }

    /// @dev A response that is not in the source's shape gives no capture, so no proof can be built from it.
    function test_recorded_requestCapturesNothingFromAnotherShape() public {
        (string memory rate, string memory date) = _extract('{"unrelated":"1.0"}');
        assertEq(rate, "");
        assertEq(date, "");
    }

    function _response() internal returns (string memory) {
        string[] memory command = new string[](2);
        command[0] = "cat";
        command[1] = responsePath();
        return string(vm.ffi(command));
    }

    /// @dev Python's regex engine runs the request's pattern over the response, as the attestor's does.
    function _extract(string memory response) internal returns (string memory rate, string memory date) {
        string[] memory command = new string[](6);
        command[0] = "python3";
        command[1] = "-I";
        command[2] = "-c";
        command[3] =
            "import re,sys,json;m=re.search(sys.argv[1].replace('(?<','(?P<'),sys.argv[2]);print(json.dumps(m.groupdict() if m else {'rate':'','date':''}))";
        command[4] = vm.parseJsonString(request, ".responseMatches[0].value");
        command[5] = response;
        string memory out = string(vm.ffi(command));
        rate = vm.parseJsonString(out, ".rate");
        date = vm.parseJsonString(out, ".date");
    }
}

/// @notice The Central Bank of Argentina's latest official quote, `config/ars.config.toml`.
contract OracleZkArsRequestTest is OracleZkRecordedResponseTest {
    function configPath() internal pure override returns (string memory) {
        return "config/ars.config.toml";
    }

    function responsePath() internal pure override returns (string memory) {
        return "test/fixtures/ars_bcra_latest.json";
    }

    function expectedRateText() internal pure override returns (string memory) {
        return "1621.00000000";
    }

    function expectedDateText() internal pure override returns (string memory) {
        return "2026-12-04";
    }

    function expectedRate() internal pure override returns (uint256) {
        return 1621e18;
    }

    function expectedObservedAt() internal pure override returns (uint256) {
        return 1_796_342_400;
    }

    function expectedFormat() internal pure override returns (DataTypes.SourceDateFormat) {
        return DataTypes.SourceDateFormat.IsoDate;
    }

    function expectedAge() internal pure override returns (uint64) {
        return 8 days;
    }
}

/// @notice The Colombian official exchange rate (TRM) table, `config/cop.config.toml`.
/// @dev The record's date is the start of its validity, written with a time of day.
contract OracleZkCopRequestTest is OracleZkRecordedResponseTest {
    function configPath() internal pure override returns (string memory) {
        return "config/cop.config.toml";
    }

    function responsePath() internal pure override returns (string memory) {
        return "test/fixtures/cop_trm_latest.json";
    }

    function expectedRateText() internal pure override returns (string memory) {
        return "3523.12";
    }

    function expectedDateText() internal pure override returns (string memory) {
        return "2026-12-05T00:00:00.000";
    }

    function expectedRate() internal pure override returns (uint256) {
        return 3523.12e18;
    }

    function expectedObservedAt() internal pure override returns (uint256) {
        return 1_796_428_800;
    }

    function expectedFormat() internal pure override returns (DataTypes.SourceDateFormat) {
        return DataTypes.SourceDateFormat.IsoDate;
    }

    function expectedAge() internal pure override returns (uint64) {
        return 8 days;
    }
}

/// @notice The Central Bank of Brazil's PTAX quote, `config/brl.config.toml`.
/// @dev The record's date is the quote's date and time, written with a space between them.
contract OracleZkBrlRequestTest is OracleZkRecordedResponseTest {
    function configPath() internal pure override returns (string memory) {
        return "config/brl.config.toml";
    }

    function responsePath() internal pure override returns (string memory) {
        return "test/fixtures/brl_ptax_latest.json";
    }

    function expectedRateText() internal pure override returns (string memory) {
        return "5.69340";
    }

    function expectedDateText() internal pure override returns (string memory) {
        return "2026-12-04 13:09:23.81406";
    }

    function expectedRate() internal pure override returns (uint256) {
        return 5.6934e18;
    }

    function expectedObservedAt() internal pure override returns (uint256) {
        return 1_796_342_400;
    }

    function expectedFormat() internal pure override returns (DataTypes.SourceDateFormat) {
        return DataTypes.SourceDateFormat.IsoDate;
    }

    function expectedAge() internal pure override returns (uint64) {
        return 8 days;
    }
}
