// The gate's floor and the proofs it lets publish, with the source date check of the shipped publishRate
// (OracleZk._observedAt, 09b858ed). Own file: by topic only.

import "setup/OracleGate_LinkedOracleZk_base.spec";
import "OracleGate_LinkedOracleZk_valid_state.spec";
import "../OracleZk/setup/OracleZk_date_policy_definitions.spec";

using OracleZkProofDecoder as _OracleZkProofDecoder;
using OracleZkProofIdentifierReader as _OracleZkProofIdentifierReader;

// The proof is free calldata, read by the decoders: a proof an encoder harness builds in the rule never reached the
// parse in this scene, while a free proof is parsed and published under the same keys.

// The scene's two JSON readers, each text capped as the proof is: an uncapped text moves the free-memory pointer past
// 2^64, where solc's allocation guard reverts after the parse. An override binds only in the spec a conf verifies.

// A top level string member, empty when missing or not a string, or a refusal of malformed JSON
override function extractTopLevelFieldParserCVL() returns string {
    bool malformed;
    string field;
    ghostOzParserTopLevelFieldCount = ghostOzParserTopLevelFieldCount + 1;
    if (malformed) {
        ghostOzParserRefusals = ghostOzParserRefusals + 1;
        revert("ReclaimProofUtils__MalformedJson");
    }
    require(to_mathint(field.length) < 2^24, "SCOPE: a text below 2^24 bytes, as the proof it comes from");
    ghostOzParserTopLevelFieldEmptyLast = field.length == 0;
    return field;
}

// A string member of a top level object member, empty when either is missing, or a refusal of malformed JSON
override function extractNestedFieldParserCVL() returns string {
    bool malformed;
    string field;
    ghostOzParserNestedFieldCount = ghostOzParserNestedFieldCount + 1;
    if (malformed) {
        ghostOzParserRefusals = ghostOzParserRefusals + 1;
        revert("ReclaimProofUtils__MalformedJson");
    }
    require(to_mathint(field.length) < 2^24, "SCOPE: a text below 2^24 bytes, as the proof it comes from");
    ghostOzParserNestedFieldEmptyLast = field.length == 0;
    return field;
}

// --- high_level ---

// GZ-HL-02b: any parsed, verified current-epoch proof with an admitted date, signed past the floor, is published.
// NOTE: The proof is not signed after the block's time.
// NOTE: The floor is the gate's newest accepted print, waiting, live or dropped by a rebind, which publishRate reads.
// NOTE: publishRate also refuses a proof whose source date is missing, malformed, after the claim or older than the
// request's source age (OracleZk._observedAt). The request's date policy is the one registerProofRequest stores
// (ozRequireRegisteredDatePolicy).
rule hlGzAProofOfTheCurrentEpochWithAnAdmittedDateAboveTheGatesFloorIsPublished(env e, bytes proof) {
    setupOracleGateLinkedOracleZkValidState(e);
    requireInvariant boundRequestOnlyForRegisteredCurrency(e);
    ozRequireRegisteredDatePolicy(e);
    require(to_mathint(proof.length) < 2^24, "SAFE: no pool accepts a transaction over 128 KiB of calldata");
    require(ghostOzProofRequestVerifier == _ReclaimVerifierStub, "SCOPE: the bound verifier is the scene's stub");
    uint32 timestampS = _OracleZkProofDecoder.decodeTimestamp(e, proof);
    bool signedTimeAdmitted = timestampS != 0 && to_mathint(timestampS) <= to_mathint(e.block.timestamp);
    require(signedTimeAdmitted, "SCOPE: a signed time the publication's own check admits");
    bool verifierAccepts =
        !_ReclaimVerifierStub.refuses(_OracleZkProofIdentifierReader.decodeIdentifier(e, proof), timestampS);
    require(verifierAccepts, "SCOPE: a claim the bound verifier accepts");
    mathint floorBefore = _OracleGate.lastAcceptedPublishedAt(e, ghostOzCurrencyId);
    bool aboveFloor = to_mathint(timestampS) > floorBefore;
    bool currentEpoch = _OracleZkProofDecoder.decodeEpoch(e, proof) == ghostRvCurrentEpoch32[_ReclaimVerifierStub];
    mathint parsesBefore = ghostOzParserParseRateCount;
    mathint refusalsBefore = ghostOzParserRefusals;
    mathint datesBefore = ghostOzParserParseDateCount;

    _OracleZk.publishRate@withrevert(e, ghostOzCurrencyId, proof);
    bool reverted = lastReverted;

    bool parsed = ghostOzParserParseRateCount == parsesBefore + 1 && ghostOzParserRefusals == refusalsBefore;
    bool dateAdmitted = ozSourceDateAdmitted(e, datesBefore, timestampS);
    assert(parsed && dateAdmitted && currentEpoch && aboveFloor => !reverted,
        "a parsed proof of the current epoch with an admitted date, newer than the gate's floor, is published");
}

// --- reachability ---

// GZ-RC-06e: a current-epoch proof with an admitted date, newer than the live print, can be refused.
// NOTE: The parse, date and epoch pass, so only the gate's floor, set by a waiting or dropped print, can refuse.
rule rcGzAProofWithAnAdmittedDateNewerThanTheAcceptedPrintCanStillRevert(env e, bytes proof) {
    setupOracleGateLinkedOracleZkValidState(e);
    requireInvariant boundRequestOnlyForRegisteredCurrency(e);
    ozRequireRegisteredDatePolicy(e);
    require(to_mathint(proof.length) < 2^24, "SCOPE: a proof below 2^24 bytes of calldata");
    require(ghostOzProofRequestVerifier == _ReclaimVerifierStub, "SCOPE: the bound verifier is the scene's stub");
    uint32 timestampS = _OracleZkProofDecoder.decodeTimestamp(e, proof);
    require(timestampS != 0 && to_mathint(timestampS) <= to_mathint(e.block.timestamp),
        "SCOPE: a signed time the publication's own check admits");
    require(!_ReclaimVerifierStub.refuses(_OracleZkProofIdentifierReader.decodeIdentifier(e, proof), timestampS),
        "SCOPE: a claim the bound verifier accepts");
    require(_OracleZkProofDecoder.decodeEpoch(e, proof) == ghostRvCurrentEpoch32[_ReclaimVerifierStub],
        "SCOPE: a claim of the verifier's current epoch");
    mathint acceptedBefore = ghostOgAcceptedPublishedAt64;
    mathint parsesBefore = ghostOzParserParseRateCount;
    mathint refusalsBefore = ghostOzParserRefusals;
    mathint datesBefore = ghostOzParserParseDateCount;

    _OracleZk.publishRate@withrevert(e, ghostOzCurrencyId, proof);
    bool reverted = lastReverted;

    satisfy(reverted && ghostOzParserParseRateCount == parsesBefore + 1 && ghostOzParserRefusals == refusalsBefore
        && ozSourceDateAdmitted(e, datesBefore, timestampS) && to_mathint(timestampS) > acceptedBefore,
        "a newer proof with an admitted date can revert though the live accepted print is older");
}
