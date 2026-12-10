// A publication is refused for a zero, future or pre-floor signing time, and only over provenance, floor or epoch. Own file: by topic only.

import "OracleZk_valid_state.spec";
import "setup/OracleZk_solo.spec";
import "setup/OracleZk_decoded_properties_definitions.spec";

using OracleZkProofIdentifierReader as _OracleZkProofIdentifierReader;

// Every way the fixed publishRate refuses a proof is one of its provenance, the gate's floor or its epoch; the proof
// is free bytes, and the decoder reads its fields from the very bytes publishRate decodes.

// The scene's two JSON readers, each text capped by the proof it is read from; an override binds only in the spec a
// conf verifies.

// A top level string member, empty when missing or not a string, or a refusal of malformed JSON
override function extractTopLevelFieldParserCVL() returns string {
    bool malformed;
    string field;
    ghostOzParserTopLevelFieldCount = ghostOzParserTopLevelFieldCount + 1;
    if (malformed) {
        ghostOzParserRefusals = ghostOzParserRefusals + 1;
        revert("ReclaimProofUtils__MalformedJson");
    }
    require(to_mathint(field.length) < 2^24, "SAFE: no pool accepts a transaction over 128 KiB of calldata");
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
    require(to_mathint(field.length) < 2^24, "SAFE: no pool accepts a transaction over 128 KiB of calldata");
    ghostOzParserNestedFieldEmptyLast = field.length == 0;
    return field;
}

// --- reverts ---

// OZ-RV-09a: publishRate refuses a proof signed at zero, after the current block, or not after the gate's floor.
rule rvOzPublishRateRefusesAStampNotAfterTheGatesFloor(env e, bytes proof) {
    setupOracleZkValidState(e);

    // SAFE: bytes that do not decode as a proof drop here; publishRate's own decode refuses them, so none is lost.
    uint32 signedAt = _OracleZkProofDecoder.decodeTimestamp(e, proof);
    address gateAddress = _OracleZk.gate();
    mathint floorBefore = ghostOgCvlLastAcceptedPublishedAt64[gateAddress][ghostOzCurrencyId];
    bool badStamp = signedAt == 0 || signedAt > e.block.timestamp || to_mathint(signedAt) <= floorBefore;

    _OracleZk.publishRate@withrevert(e, ghostOzCurrencyId, proof);
    bool reverted = lastReverted;

    assert(badStamp => reverted, "a proof stamped at zero, in the future or not after the gate's floor is refused");
}

// OZ-RV-12a: publishing refuses a proof only over its form, provenance, timestamp, the gate's floor or its epoch.
// NOTE: Never over the value the parser returns; the real poke never reverts, by rvOgPokeOfTheCurrencyAlwaysAnswers.
rule rvOzPublishRateRefusesOnlyForItsProvenanceTheFloorOrTheEpoch(env e, bytes proof) {
    setupOracleZkValidState(e);
    require(to_mathint(proof.length) < 2^24, "SAFE: no pool accepts a transaction over 128 KiB of calldata");
    // SAFE: the pinned id's request reads back; solc writes no other encoding of the stored prefix.
    address verifierRead; string prefixRead; bytes32 parametersHashRead;
    verifierRead, prefixRead, parametersHashRead = _OracleZk.proofRequests(e, ghostOzCurrencyId);

    // SAFE: bytes that do not decode as a proof drop here; publishRate's own decode refuses them, a refusal of form.
    bool notHttp = !_OracleZkProofDecoder.isHttpProvider(e, proof);
    bool otherRequest = _OracleZkProofDecoder.parametersHash(e, proof) != ghostOzProofRequestParametersHash;
    uint32 timestampS = _OracleZkProofDecoder.decodeTimestamp(e, proof);
    bool badTime = timestampS == 0 || to_mathint(timestampS) > to_mathint(e.block.timestamp);
    address gateAddress = _OracleZk.gate();
    bool notAfterFloor = to_mathint(timestampS) <= ghostOgCvlLastAcceptedPublishedAt64[gateAddress][ghostOzCurrencyId];
    bool otherEpoch = _OracleZkProofDecoder.decodeEpoch(e, proof) != ghostRvCurrentEpoch32[verifierRead];
    bool verifierRefuses = _ReclaimVerifierStub.refuses(_OracleZkProofIdentifierReader.decodeIdentifier(e, proof),
        timestampS);

    mathint refusalsBefore = ghostOzParserRefusals;
    mathint prefixChecksBefore = ghostOzParserStartsWithCount;
    mathint nestedReadsBefore = ghostOzParserNestedFieldCount;

    _OracleZk.publishRate@withrevert(e, ghostOzCurrencyId, proof);
    bool reverted = lastReverted;

    bool parserRefused = ghostOzParserRefusals != refusalsBefore;
    bool prefixRefused = ghostOzParserStartsWithCount == prefixChecksBefore + 1 && !ghostOzParserStartsWithLast;
    bool rateEmpty = ghostOzParserNestedFieldCount == nestedReadsBefore + 1 && ghostOzParserNestedFieldEmptyLast;

    assert(reverted => notHttp || otherRequest || prefixRefused || parserRefused || rateEmpty || badTime
        || notAfterFloor || otherEpoch || verifierRefuses,
        "a proof is refused only for its provenance, the gate's floor or its epoch, never for a parsed rate's value");
}
