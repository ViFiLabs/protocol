// publishRate on the proof itself: its print time, and refusals by provider, parameters or signing time. Own file: a run with the decoder.

import "OracleZk_valid_state.spec";
import "setup/OracleZk_solo.spec";
import "setup/OracleZk_decoded_properties_definitions.spec";

// The rules of publishRate whose premise or claim reads the proof itself: each takes the proof as free bytes and reads
// its provider, its parameters or its signed time through the decoder, which decodes them as publishRate does.

// --- unit_tests ---

// OZ-UT-08: publishRate records the proof's signing time as its currency's print time.
rule utOzPublishRateStoresTheProofsSignedTime(env e, bytes proof) {
    setupOracleZkValidState(e);

    // SAFE: bytes that do not decode as a proof drop here; publishRate's own decode refuses them, so none is lost.
    uint32 signedAt = _OracleZkProofDecoder.decodeTimestamp(e, proof);

    _OracleZk.publishRate(e, ghostOzCurrencyId, proof);

    assert(ghostOzPrintPublishedAt64 == signedAt, "a publication stores the time the proof was signed at");
}

// --- reverts ---

// OZ-RV-06: publishRate refuses a proof whose provider is not http.
rule rvOzPublishRateRefusesAProviderOtherThanHttp(env e, bytes proof) {
    setupOracleZkValidState(e);

    // SAFE: bytes that do not decode as a proof drop here; publishRate's own decode refuses them, so none is lost.
    bool notHttp = !_OracleZkProofDecoder.isHttpProvider(e, proof);

    _OracleZk.publishRate@withrevert(e, ghostOzCurrencyId, proof);
    bool reverted = lastReverted;

    assert(notHttp => reverted, "a proof from a provider other than http is refused");
}

// OZ-RV-07: publishRate refuses a proof whose parameters do not hash to the currency's bound parameters hash.
rule rvOzPublishRateRefusesParametersOtherThanTheBoundOnes(env e, bytes proof) {
    setupOracleZkValidState(e);

    // SAFE: bytes that do not decode as a proof drop here; publishRate's own decode refuses them, so none is lost.
    bool otherParameters = _OracleZkProofDecoder.parametersHash(e, proof) != ghostOzProofRequestParametersHash;

    _OracleZk.publishRate@withrevert(e, ghostOzCurrencyId, proof);
    bool reverted = lastReverted;

    assert(otherParameters => reverted, "a proof over other request parameters is refused");
}

// OZ-RV-09: publishRate refuses a proof signed at zero, after the current block, or at or before the last print.
rule rvOzPublishRateRefusesAStampNotNewerThanThePrint(env e, bytes proof) {
    setupOracleZkValidState(e);

    // SAFE: bytes that do not decode as a proof drop here; publishRate's own decode refuses them, so none is lost.
    uint32 signedAt = _OracleZkProofDecoder.decodeTimestamp(e, proof);
    bool badStamp = signedAt == 0 || signedAt > e.block.timestamp || signedAt <= ghostOzPrintPublishedAt64;

    _OracleZk.publishRate@withrevert(e, ghostOzCurrencyId, proof);
    bool reverted = lastReverted;

    assert(badStamp => reverted, "a proof stamped at zero, in the future or not newer is refused");
}
