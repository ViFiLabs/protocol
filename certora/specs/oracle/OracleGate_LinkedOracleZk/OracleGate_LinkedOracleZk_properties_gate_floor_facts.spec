// Under the gate's facts a current-epoch proof above the floor publishes, also over a stored print above it. Own file: its own definitions.

import "setup/OracleGate_LinkedOracleZk_base.spec";
import "OracleGate_LinkedOracleZk_valid_state.spec";
import "setup/OracleGate_LinkedOracleZk_properties_gate_floor_facts_definitions.spec";

using OracleZkProofDecoder as _OracleZkProofDecoder;
using OracleZkProofIdentifierReader as _OracleZkProofIdentifierReader;

// The gate floor's two reaches from a start that meets the gate's four proved facts, on a free proof the decoders read.

// The scene's two JSON readers, each text capped as the proof is, word for word as the gate floor spec states them:
// an override binds only in the spec a conf verifies.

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

// GZ-RC-06d: under the gate's facts a proof past its floor can be published over a stored print no older than it.
// NOTE: The control of the stored print's reach, from a start that meets the gate's four proved facts.
rule rcGzANewerProofIsPublishedOverAStoredPrintAboveTheFloorUnderTheGatesFacts(env e, bytes proof) {
    setupOracleGateLinkedOracleZkValidState(e);
    requireInvariant boundRequestOnlyForRegisteredCurrency(e);
    requireTheGatesFourFactsGZ();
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
        "SCOPE: a stored print at or after the proof, which is newer than the gate's floor");
    mathint parsesBefore = ghostOzParserParseRateCount;
    mathint refusalsBefore = ghostOzParserRefusals;

    _OracleZk.publishRate(e, ghostOzCurrencyId, proof);

    satisfy(ghostOzParserParseRateCount == parsesBefore + 1 && ghostOzParserRefusals == refusalsBefore,
        "a newer proof is published over a stored print above the gate's floor");
}

// GZ-RC-09: under the gate's facts a parsed proof of the current epoch above its floor can be published.
// NOTE: The premise of the floor's publication rule met on a completed call, from a start that meets the four facts.
rule rcGzAParsedProofOfTheCurrentEpochAboveTheFloorIsPublishedUnderTheGatesFacts(env e, bytes proof) {
    setupOracleGateLinkedOracleZkValidState(e);
    requireInvariant boundRequestOnlyForRegisteredCurrency(e);
    requireTheGatesFourFactsGZ();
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

    _OracleZk.publishRate(e, ghostOzCurrencyId, proof);

    bool parsed = ghostOzParserParseRateCount == parsesBefore + 1 && ghostOzParserRefusals == refusalsBefore;
    satisfy(parsed && currentEpoch && to_mathint(timestampS) > floorBefore,
        "a parsed proof of the current epoch above the floor is published");
}
