// Publishing turns a proof down only over where it came from, never over the value the parser returns. Own file: by topic only.

import "OracleZk_valid_state.spec";
import "setup/OracleZk_solo.spec";
import "setup/OracleZk_decoded_properties_definitions.spec";

using OracleZkProofIdentifierReader as _OracleZkProofIdentifierReader;

// Every way publishRate refuses a proof is one of its provenance; the proof is free bytes, and the decoder reads its
// provider, parameters, signed time and claim identifier from the very bytes publishRate decodes.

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

// OZ-RV-12: publishing turns a proof down only over where it came from, never over the value the parser returns.
// NOTE: The real poke never reverts, by rvOgPokeOfTheCurrencyAlwaysAnswers.
rule rvOzPublishRateRefusesOnlyForItsProvenance(env e, bytes proof) {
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
    bool notNewer = to_mathint(timestampS) <= ghostOzPrintPublishedAt64;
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

    assert(reverted => notHttp || otherRequest || prefixRefused || parserRefused || rateEmpty || badTime || notNewer
        || verifierRefuses,
        "a proof is refused only for its provenance, never for the value of a rate the parser returns");
}
