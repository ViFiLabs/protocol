// Whether a proof newer than the accepted print is published, and that it can still revert. Own file: by topic only.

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

// GZ-HL-02: publishRate never refuses as not newer a proof newer than the gate's accepted print.
rule hlGzAProofNewerThanTheAcceptedPrintIsNotRefusedAsNotNewer(env e, bytes proof) {
    setupOracleGateLinkedOracleZkValidState(e);
    requireInvariant boundRequestOnlyForRegisteredCurrency(e);
    require(to_mathint(proof.length) < 2^24, "SAFE: no pool accepts a transaction over 128 KiB of calldata");
    require(ghostOzProofRequestVerifier == _ReclaimVerifierStub, "SCOPE: the bound verifier is the scene's stub");
    uint32 timestampS = _OracleZkProofDecoder.decodeTimestamp(e, proof);
    require(timestampS != 0 && to_mathint(timestampS) <= to_mathint(e.block.timestamp),
        "SCOPE: a signed time the publication's own check admits");
    require(!_ReclaimVerifierStub.refuses(_OracleZkProofIdentifierReader.decodeIdentifier(e, proof), timestampS),
        "SCOPE: a claim the bound verifier accepts");
    mathint acceptedBefore = ghostOgAcceptedPublishedAt64;
    mathint parsesBefore = ghostOzParserParseRateCount;
    mathint refusalsBefore = ghostOzParserRefusals;

    _OracleZk.publishRate@withrevert(e, ghostOzCurrencyId, proof);
    bool reverted = lastReverted;

    bool parsed = ghostOzParserParseRateCount == parsesBefore + 1 && ghostOzParserRefusals == refusalsBefore;
    assert(parsed && to_mathint(timestampS) > acceptedBefore => !reverted,
        "a parsed proof newer than the accepted print is published");
}

// GZ-RC-06: a parsed proof newer than the gate's live accepted print can still make publishRate revert.
rule rcGzAProofNewerThanTheAcceptedPrintCanStillRevert(env e, bytes proof) {
    setupOracleGateLinkedOracleZkValidState(e);
    requireInvariant boundRequestOnlyForRegisteredCurrency(e);
    require(to_mathint(proof.length) < 2^24, "SCOPE: a proof below 2^24 bytes of calldata");
    require(ghostOzProofRequestVerifier == _ReclaimVerifierStub, "SCOPE: the bound verifier is the scene's stub");
    uint32 timestampS = _OracleZkProofDecoder.decodeTimestamp(e, proof);
    require(timestampS != 0 && to_mathint(timestampS) <= to_mathint(e.block.timestamp),
        "SCOPE: a signed time the publication's own check admits");
    require(!_ReclaimVerifierStub.refuses(_OracleZkProofIdentifierReader.decodeIdentifier(e, proof), timestampS),
        "SCOPE: a claim the bound verifier accepts");
    mathint acceptedBefore = ghostOgAcceptedPublishedAt64;
    mathint parsesBefore = ghostOzParserParseRateCount;
    mathint refusalsBefore = ghostOzParserRefusals;

    _OracleZk.publishRate@withrevert(e, ghostOzCurrencyId, proof);
    bool reverted = lastReverted;

    satisfy(reverted && ghostOzParserParseRateCount == parsesBefore + 1 && ghostOzParserRefusals == refusalsBefore
        && to_mathint(timestampS) > acceptedBefore, "a newer proof can revert though the accepted print is older");
}
