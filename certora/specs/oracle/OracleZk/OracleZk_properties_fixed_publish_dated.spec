// The only reasons a publication is refused, with the source date check of the shipped publishRate
// (OracleZk._observedAt, 09b858ed), and the date policy a registration stores. Own file: by topic only.

import "OracleZk_valid_state.spec";
import "setup/OracleZk_solo.spec";
import "setup/OracleZk_decoded_properties_definitions.spec";
import "setup/OracleZk_date_policy_definitions.spec";

using OracleZkProofIdentifierReader as _OracleZkProofIdentifierReader;

// The scene's two JSON readers, each text capped by the proof it is read from, as in the fixed publish file: an
// override binds only in the spec a conf verifies.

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

// --- high_level ---

// OZ-HL-17: a registration stores the source date format and source age it is given.
rule hlOzRegisterProofRequestStoresTheDatePolicy(env e, bytes32 id, DataTypes.RateProofRequestParams request) {
    setupOracleZkValidState(e);

    _OracleZk.registerProofRequest(e, id, request);

    DataTypes.SourceDateFormat dateFormatAfter; uint64 maxSourceAgeAfter;
    dateFormatAfter, maxSourceAgeAfter = _OracleZk.sourceDatePolicy(e, id);

    assert(dateFormatAfter == request.dateFormat && maxSourceAgeAfter == request.maxSourceAge,
        "the currency's request keeps the date format and the source age handed in");
}

// --- reverts ---

// OZ-RV-12b: publishing refuses a proof only over form, provenance, timestamp, source date, gate floor or epoch.
// NOTE: Never over the value the parser returns; the real poke never reverts, by rvOgPokeOfTheCurrencyAlwaysAnswers.
// NOTE: The source date refuses when it is missing, malformed, after the claim or older than the request's source age
// (OracleZk._observedAt). The request's date policy is the one registerProofRequest stores
// (ozRequireRegisteredDatePolicy).
rule rvOzPublishRateRefusesOnlyForItsProvenanceTheSourceDateTheFloorOrTheEpoch(env e, bytes proof) {
    setupOracleZkValidState(e);
    ozRequireRegisteredDatePolicy(e);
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
    mathint datesBefore = ghostOzParserParseDateCount;

    _OracleZk.publishRate@withrevert(e, ghostOzCurrencyId, proof);
    bool reverted = lastReverted;

    bool parserRefused = ghostOzParserRefusals != refusalsBefore;
    bool prefixRefused = ghostOzParserStartsWithCount == prefixChecksBefore + 1 && !ghostOzParserStartsWithLast;
    bool rateEmpty = ghostOzParserNestedFieldCount == nestedReadsBefore + 1 && ghostOzParserNestedFieldEmptyLast;
    bool dateRefused = ozSourceDateRefused(e, nestedReadsBefore, datesBefore, timestampS);

    assert(reverted => notHttp || otherRequest || prefixRefused || parserRefused || rateEmpty || badTime
        || dateRefused || notAfterFloor || otherEpoch || verifierRefuses,
        "a proof is refused only for its provenance, source date, the gate's floor or its epoch, never a parsed rate");
}
