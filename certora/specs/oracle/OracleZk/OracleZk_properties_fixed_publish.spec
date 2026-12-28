// A publication is refused for a zero, future or pre-floor signing time. Own file: by topic only.

import "OracleZk_valid_state.spec";
import "setup/OracleZk_solo.spec";
import "setup/OracleZk_decoded_properties_definitions.spec";

using OracleZkProofIdentifierReader as _OracleZkProofIdentifierReader;

// The proof is free bytes, and the decoder reads its fields from the very bytes publishRate decodes.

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

// OZ-RV-09a: publishRate refuses a signed time of zero, in the future or not past the floor.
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

// OZ-RV-09b: publishRate refuses a proof signed at zero or after the current block.
rule rvOzPublishRateRefusesAStampAtZeroOrInTheFuture(env e, bytes proof) {
    setupOracleZkValidState(e);

    // SAFE: bytes that do not decode as a proof drop here; publishRate's own decode refuses them, so none is lost.
    uint32 signedAt = _OracleZkProofDecoder.decodeTimestamp(e, proof);
    bool badTime = signedAt == 0 || to_mathint(signedAt) > to_mathint(e.block.timestamp);

    _OracleZk.publishRate@withrevert(e, ghostOzCurrencyId, proof);
    bool reverted = lastReverted;

    assert(badTime => reverted, "a proof stamped at zero or in the future is refused");
}
