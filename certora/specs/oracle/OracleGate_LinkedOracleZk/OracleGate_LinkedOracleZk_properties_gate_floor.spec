// A current-epoch proof signed past the floor is never refused; a stored print over it can get newer ones refused. Own file: by topic only.

import "setup/OracleGate_LinkedOracleZk_base.spec";
import "OracleGate_LinkedOracleZk_valid_state.spec";

using OracleZkProofDecoder as _OracleZkProofDecoder;
using OracleZkProofIdentifierReader as _OracleZkProofIdentifierReader;

// The proof is free calldata, read by the decoders: a proof an encoder harness builds in the rule never reached the
// parse in this scene, while a free proof is parsed and published under the same keys.

// The scene's two JSON readers, each text capped as the proof is: an uncapped text moves the free-memory pointer past
// 2^64, where solc's allocation guard reverts after the parse.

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

// GZ-HL-02a: publishRate takes any parsed, verified current-epoch proof signed after the floor, not post-dated.
// NOTE: The floor is the gate's newest accepted print, waiting or live, the one the fixed publishRate orders by.
rule hlGzAProofOfTheCurrentEpochAboveTheGatesFloorIsPublished(env e, bytes proof) {
    setupOracleGateLinkedOracleZkValidState(e);
    requireInvariant boundRequestOnlyForRegisteredCurrency(e);
    require(to_mathint(proof.length) < 2^24, "SAFE: no pool accepts a transaction over 128 KiB of calldata");
    require(ghostOzProofRequestVerifier == _ReclaimVerifierStub, "SCOPE: the bound verifier is the scene's stub");
    uint32 timestampS = _OracleZkProofDecoder.decodeTimestamp(e, proof);
    require(timestampS != 0 && to_mathint(timestampS) <= to_mathint(e.block.timestamp),
        "SCOPE: a signed time the publication's own check admits");
    require(!_ReclaimVerifierStub.refuses(_OracleZkProofIdentifierReader.decodeIdentifier(e, proof), timestampS),
        "SCOPE: a claim the bound verifier accepts");
    mathint floorBefore = _OracleGate.lastAcceptedPublishedAt(e, ghostOzCurrencyId);
    bool currentEpoch = _OracleZkProofDecoder.decodeEpoch(e, proof) == ghostRvCurrentEpoch32[_ReclaimVerifierStub];
    mathint parsesBefore = ghostOzParserParseRateCount;
    mathint refusalsBefore = ghostOzParserRefusals;

    _OracleZk.publishRate@withrevert(e, ghostOzCurrencyId, proof);
    bool reverted = lastReverted;

    bool parsed = ghostOzParserParseRateCount == parsesBefore + 1 && ghostOzParserRefusals == refusalsBefore;
    assert(parsed && currentEpoch && to_mathint(timestampS) > floorBefore => !reverted,
        "a parsed proof of the current epoch newer than the gate's floor is published");
}

// GZ-RC-06a: a stored print above the gate's floor can make a newer proof of the current epoch revert.
// NOTE: Expected unsatisfiable on the fixed code, which orders a proof by the gate's floor, never by the stored print.
rule rcGzAStoredPrintAboveTheGatesFloorCanBlockANewerProof(env e, bytes proof) {
    setupOracleGateLinkedOracleZkValidState(e);
    requireInvariant boundRequestOnlyForRegisteredCurrency(e);
    require(to_mathint(proof.length) < 2^24, "SCOPE: a proof below 2^24 bytes of calldata");
    require(ghostOzProofRequestVerifier == _ReclaimVerifierStub, "SCOPE: the bound verifier is the scene's stub");
    uint32 timestampS = _OracleZkProofDecoder.decodeTimestamp(e, proof);
    require(timestampS != 0 && to_mathint(timestampS) <= to_mathint(e.block.timestamp),
        "SCOPE: a signed time the publication's own check admits");
    require(!_ReclaimVerifierStub.refuses(_OracleZkProofIdentifierReader.decodeIdentifier(e, proof), timestampS),
        "SCOPE: a claim the bound verifier accepts");
    require(_OracleZkProofDecoder.decodeEpoch(e, proof) == ghostRvCurrentEpoch32[_ReclaimVerifierStub],
        "SCOPE: a claim of the verifier's current epoch");
    mathint floorBefore = _OracleGate.lastAcceptedPublishedAt(e, ghostOzCurrencyId);
    require(ghostOzPrintPublishedAt64 >= to_mathint(timestampS) && to_mathint(timestampS) > floorBefore,
        "SCOPE: the cause pinned: a stored print at or after the proof, which is newer than the gate's floor");
    mathint parsesBefore = ghostOzParserParseRateCount;
    mathint refusalsBefore = ghostOzParserRefusals;

    _OracleZk.publishRate@withrevert(e, ghostOzCurrencyId, proof);
    bool reverted = lastReverted;

    satisfy(reverted && ghostOzParserParseRateCount == parsesBefore + 1 && ghostOzParserRefusals == refusalsBefore,
        "a stored print above the gate's floor blocks a newer proof");
}

