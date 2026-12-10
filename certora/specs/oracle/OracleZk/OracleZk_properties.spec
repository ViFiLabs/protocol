// OracleZk: how its rates, proof requests and prefixes change, how publishing calls the gate, what it refuses. Own file: by topic only.

import "OracleZk_valid_state.spec";
import "setup/OracleZk_solo.spec";
import "setup/OracleZk_properties_definitions.spec";

// --- variable_transitions ---

// OZ-VT-01: a currency's bound proof request changes only by registering one.
// NOTE: the URL prefix is read by its length, so a rewrite of the prefix at the same length is outside this rule.
rule vtOzProofRequestMovesOnlyThroughRegisterProofRequest(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_OZ(f) } {
    env eFunc;
    SETUP_FULL_OZ(e, eFunc);

    address verifierBefore = ghostOzProofRequestVerifier;
    bytes32 parametersHashBefore = ghostOzProofRequestParametersHash;
    // SAFE: the pinned id's request reads back; solc writes no other encoding of the stored prefix.
    address verifierRead; string prefixBefore; bytes32 parametersHashRead;
    verifierRead, prefixBefore, parametersHashRead = _OracleZk.proofRequests(e, ghostOzCurrencyId);
    mathint prefixLengthBefore = prefixBefore.length;

    f(eFunc, args);

    // SAFE: the pinned id's request reads back; solc writes no other encoding of the stored prefix.
    address verifierReadAfter; string prefixAfter; bytes32 parametersHashReadAfter;
    verifierReadAfter, prefixAfter, parametersHashReadAfter = _OracleZk.proofRequests(e, ghostOzCurrencyId);
    mathint prefixLengthAfter = prefixAfter.length;

    bool requestMoved = ghostOzProofRequestVerifier != verifierBefore
        || ghostOzProofRequestParametersHash != parametersHashBefore || prefixLengthAfter != prefixLengthBefore;
    bool throughRegister = f.selector == sig:registerProofRequest(bytes32, DataTypes.RateProofRequestParams).selector;

    assert(requestMoved => throughRegister, "only registerProofRequest moves a bound proof request");
}

// OZ-VT-02: a currency's stored rate is only ever replaced by one signed strictly later.
rule vtOzPrintsMoveForward(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_OZ(f) } {
    env eFunc;
    SETUP_FULL_OZ(e, eFunc);

    mathint stampBefore = ghostOzPrintPublishedAt64;
    mathint rateBefore = ghostOzPrintRate128;

    f(eFunc, args);

    bool printMoved = ghostOzPrintPublishedAt64 != stampBefore || ghostOzPrintRate128 != rateBefore;

    assert(printMoved => ghostOzPrintPublishedAt64 > stampBefore, "a print is rewritten only with a newer stamp");
}

// OZ-VT-03: a currency's bound URL prefix changes only by registering a proof request.
rule vtOzUrlPrefixBytesMoveOnlyThroughRegisterProofRequest(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_OZ(f) } {
    env eFunc;
    SETUP_FULL_OZ(e, eFunc);

    // SAFE: the pinned id's request reads back; solc writes no other encoding of the stored prefix.
    address verifierRead; string prefixBefore; bytes32 parametersHashRead;
    verifierRead, prefixBefore, parametersHashRead = _OracleZk.proofRequests(e, ghostOzCurrencyId);
    bytes32 prefixHashBefore = keccak256(prefixBefore);

    f(eFunc, args);

    // SAFE: the pinned id's request reads back; solc writes no other encoding of the stored prefix.
    address verifierReadAfter; string prefixAfter; bytes32 parametersHashReadAfter;
    verifierReadAfter, prefixAfter, parametersHashReadAfter = _OracleZk.proofRequests(e, ghostOzCurrencyId);

    bool prefixMoved = keccak256(prefixAfter) != prefixHashBefore;
    bool throughRegister = f.selector == sig:registerProofRequest(bytes32, DataTypes.RateProofRequestParams).selector;

    assert(prefixMoved => throughRegister, "only registerProofRequest rewrites a bound URL prefix");
}

// --- high_level ---

// OZ-HL-01: a successful publication asks OracleGate for an update exactly once for its currency.
rule hlOzAPublicationStandsOnlyWithTheGatesPoke(env e, bytes proof) {
    setupOracleZkValidState(e);

    address gate = _OracleZk.gate();
    mathint pokesBefore = ghostOgCvlPokeCount[gate][ghostOzCurrencyId];

    _OracleZk.publishRate(e, ghostOzCurrencyId, proof);

    assert(ghostOgCvlPokeCount[gate][ghostOzCurrencyId] == pokesBefore + 1,
        "a returning publication has poked the gate once on its currency");
}

// --- unit_tests ---

// OZ-UT-01: registering a proof request binds the given verifier to its currency.
rule utOzRegisterProofRequestStoresTheVerifier(env e, DataTypes.RateProofRequestParams request) {
    setupOracleZkValidState(e);

    _OracleZk.registerProofRequest(e, ghostOzCurrencyId, request);

    address verifierAfter = ghostOzProofRequestVerifier;

    assert(verifierAfter == request.verifier, "the currency's request names the verifier the gate handed in");
}

// OZ-UT-02: registering a proof request binds the given parameters hash to its currency.
rule utOzRegisterProofRequestStoresTheParametersHash(env e, DataTypes.RateProofRequestParams request) {
    setupOracleZkValidState(e);

    _OracleZk.registerProofRequest(e, ghostOzCurrencyId, request);

    bytes32 parametersHashAfter = ghostOzProofRequestParametersHash;

    assert(parametersHashAfter == request.parametersHash,
        "the currency's request signs for the parameters the gate handed in");
}

// OZ-UT-03: registering a proof request stores a trusted URL prefix as long as the given one.
rule utOzRegisterProofRequestStoresAPrefixOfTheGivenLength(env e, DataTypes.RateProofRequestParams request) {
    setupOracleZkValidState(e);

    _OracleZk.registerProofRequest(e, ghostOzCurrencyId, request);

    address verifierAfter; string prefixAfter; bytes32 parametersHashAfter;
    verifierAfter, prefixAfter, parametersHashAfter = _OracleZk.proofRequests(e, ghostOzCurrencyId);

    assert(prefixAfter.length == request.trustedUrlPrefix.length,
        "the currency's request keeps a prefix as long as the one handed in");
}

// OZ-UT-04: registering a proof request keeps every other currency's verifier.
rule utOzRegisterProofRequestKeepsEveryOtherCurrencysVerifier(env e, bytes32 id, bytes32 otherId,
    DataTypes.RateProofRequestParams request)
{
    setupOracleZkValidState(e);

    address otherVerifierBefore; string otherPrefixBefore; bytes32 otherParametersHashBefore;
    otherVerifierBefore, otherPrefixBefore, otherParametersHashBefore = _OracleZk.proofRequests(e, otherId);

    _OracleZk.registerProofRequest(e, id, request);

    address otherVerifierAfter; string otherPrefixAfter; bytes32 otherParametersHashAfter;
    otherVerifierAfter, otherPrefixAfter, otherParametersHashAfter = _OracleZk.proofRequests(e, otherId);

    assert(otherId != id => otherVerifierAfter == otherVerifierBefore,
        "a bind for one currency moves no other currency's verifier");
}

// OZ-UT-05: registering a proof request keeps every other currency's parameters hash.
rule utOzRegisterProofRequestKeepsEveryOtherCurrencysParametersHash(env e, bytes32 id, bytes32 otherId,
    DataTypes.RateProofRequestParams request)
{
    setupOracleZkValidState(e);

    address otherVerifierBefore; string otherPrefixBefore; bytes32 otherParametersHashBefore;
    otherVerifierBefore, otherPrefixBefore, otherParametersHashBefore = _OracleZk.proofRequests(e, otherId);

    _OracleZk.registerProofRequest(e, id, request);

    address otherVerifierAfter; string otherPrefixAfter; bytes32 otherParametersHashAfter;
    otherVerifierAfter, otherPrefixAfter, otherParametersHashAfter = _OracleZk.proofRequests(e, otherId);

    assert(otherId != id => otherParametersHashAfter == otherParametersHashBefore,
        "a bind for one currency moves no other currency's parameters hash");
}

// OZ-UT-06: registering a proof request keeps every other currency's URL prefix length.
rule utOzRegisterProofRequestKeepsEveryOtherCurrencysPrefixLength(env e, bytes32 id, bytes32 otherId,
    DataTypes.RateProofRequestParams request)
{
    setupOracleZkValidState(e);

    address otherVerifierBefore; string otherPrefixBefore; bytes32 otherParametersHashBefore;
    otherVerifierBefore, otherPrefixBefore, otherParametersHashBefore = _OracleZk.proofRequests(e, otherId);
    mathint otherPrefixLengthBefore = otherPrefixBefore.length;

    _OracleZk.registerProofRequest(e, id, request);

    address otherVerifierAfter; string otherPrefixAfter; bytes32 otherParametersHashAfter;
    otherVerifierAfter, otherPrefixAfter, otherParametersHashAfter = _OracleZk.proofRequests(e, otherId);
    mathint otherPrefixLengthAfter = otherPrefixAfter.length;

    assert(otherId != id => otherPrefixLengthAfter == otherPrefixLengthBefore,
        "a bind for one currency moves no other currency's prefix length");
}

// OZ-UT-07: publishing stores, for its currency, the rate the parser read from the proof.
rule utOzPublishRateStoresTheParsedRate(env e, bytes proof) {
    setupOracleZkValidState(e);

    _OracleZk.publishRate(e, ghostOzCurrencyId, proof);

    assert(ghostOzPrintRate128 == ghostOzParserParseRateLast, "a publication stores the rate the parser read");
}

// OZ-UT-10: registering a proof request keeps the bytes of every other currency's URL prefix.
rule utOzRegisterProofRequestKeepsEveryOtherCurrencysPrefixBytes(env e, bytes32 id, bytes32 otherId,
    DataTypes.RateProofRequestParams request)
{
    setupOracleZkValidState(e);

    address otherVerifierBefore; string otherPrefixBefore; bytes32 otherParametersHashBefore;
    otherVerifierBefore, otherPrefixBefore, otherParametersHashBefore = _OracleZk.proofRequests(e, otherId);
    bytes32 otherPrefixHashBefore = keccak256(otherPrefixBefore);

    _OracleZk.registerProofRequest(e, id, request);

    address otherVerifierAfter; string otherPrefixAfter; bytes32 otherParametersHashAfter;
    otherVerifierAfter, otherPrefixAfter, otherParametersHashAfter = _OracleZk.proofRequests(e, otherId);

    assert(otherId != id => keccak256(otherPrefixAfter) == otherPrefixHashBefore,
        "a bind for one currency rewrites no other currency's prefix bytes");
}

// OZ-UT-11: the latest-rate read returns the stored rate under the verifier's current epoch, else zero.
rule utOzLatestPrintReportsTheStoredRate(env e) {
    setupOracleZkValidState(e);

    bool currentEpoch = ghostOzPrintEpoch32 == ghostRvCurrentEpoch32[ghostOzProofRequestVerifier];

    uint256 rate; uint64 publishedAt;
    rate, publishedAt = _OracleZk.latestPrint(e, ghostOzCurrencyId);

    assert(currentEpoch => rate == ghostOzPrintRate128, "the current epoch's print reads back its stored rate");
    assert(!currentEpoch => rate == 0, "a print of another epoch reads as rate zero");
}

// OZ-UT-12: the latest-rate read returns a print's signed time under the verifier's current epoch, else zero.
rule utOzLatestPrintReportsTheStoredSignedTime(env e) {
    setupOracleZkValidState(e);

    bool currentEpoch = ghostOzPrintEpoch32 == ghostRvCurrentEpoch32[ghostOzProofRequestVerifier];
    bool printed = ghostOzPrintRate128 != 0;

    uint256 rate; uint64 publishedAt;
    rate, publishedAt = _OracleZk.latestPrint(e, ghostOzCurrencyId);

    assert(printed && currentEpoch => publishedAt == ghostOzPrintPublishedAt64,
        "the current epoch's print reads back its signed time");
    assert(!printed => publishedAt == 0, "a currency with no print reads as time zero");
    assert(!currentEpoch => publishedAt == 0, "a print of another epoch reads as time zero");
}

// OZ-UT-13: reading a currency's proof request returns the verifier it names.
rule utOzProofRequestsReportsTheStoredVerifier(env e) {
    setupOracleZkValidState(e);

    address verifier; string prefix; bytes32 parametersHash;
    verifier, prefix, parametersHash = _OracleZk.proofRequests(e, ghostOzCurrencyId);

    assert(verifier == ghostOzProofRequestVerifier, "proofRequests reports the stored verifier");
}

// OZ-UT-14: reading a currency's proof request returns the parameters hash it carries.
rule utOzProofRequestsReportsTheStoredParametersHash(env e) {
    setupOracleZkValidState(e);

    address verifier; string prefix; bytes32 parametersHash;
    verifier, prefix, parametersHash = _OracleZk.proofRequests(e, ghostOzCurrencyId);

    assert(parametersHash == ghostOzProofRequestParametersHash, "proofRequests reports the stored parameters hash");
}

// --- reachability ---

// OZ-RC-01: a currency's proof request can be rebound by OracleGate to another verifier.
rule rcOzTheGateCanRebindTheVerifier(env e, DataTypes.RateProofRequestParams request) {
    setupOracleZkValidState(e);

    address verifierBefore = ghostOzProofRequestVerifier;

    _OracleZk.registerProofRequest(e, ghostOzCurrencyId, request);

    address verifierAfter = ghostOzProofRequestVerifier;

    satisfy(verifierAfter != verifierBefore, "the gate can name a new verifier for a currency");
}

// OZ-RC-02: a currency's proof request can be rebound by OracleGate to other request parameters.
rule rcOzTheGateCanRebindTheRequestParameters(env e, DataTypes.RateProofRequestParams request) {
    setupOracleZkValidState(e);

    bytes32 parametersHashBefore = ghostOzProofRequestParametersHash;

    _OracleZk.registerProofRequest(e, ghostOzCurrencyId, request);

    bytes32 parametersHashAfter = ghostOzProofRequestParametersHash;

    satisfy(parametersHashAfter != parametersHashBefore, "the gate can name new request parameters for a currency");
}

// --- reverts ---

// OZ-RV-04: registering a proof request fails for any caller but OracleGate.
rule rvOzRegisterProofRequestRefusesACallerOtherThanTheGate(env e, bytes32 id,
    DataTypes.RateProofRequestParams request)
{
    setupOracleZkValidState(e);

    bool notGate = e.msg.sender != _OracleZk.gate();

    _OracleZk.registerProofRequest@withrevert(e, id, request);
    bool reverted = lastReverted;

    assert(notGate => reverted, "only the gate binds a proof request");
}

// OZ-RV-05: a proof request from OracleGate fails exactly for a codeless verifier, zero hash or refused prefix.
rule rvOzRegisterProofRequestFromTheGateRefusesIffABadRequest(env e, bytes32 id,
    DataTypes.RateProofRequestParams request)
{
    setupOracleZkValidState(e);

    bool notGate = e.msg.sender != _OracleZk.gate();
    require(!notGate, "SCOPE: the gate binds the request");
    bool codeless = nativeCodesize[request.verifier] == 0;
    bool zeroParametersHash = request.parametersHash == to_bytes32(0);
    mathint prefixChecksBefore = ghostOzParserValidUrlPrefixCount;
    // SAFE: the target id's request reads back; solc writes no other encoding of the stored prefix.
    address verifierBefore; string prefixBefore; bytes32 parametersHashBefore;
    verifierBefore, prefixBefore, parametersHashBefore = _OracleZk.proofRequests(e, id);

    _OracleZk.registerProofRequest@withrevert(e, id, request);
    bool reverted = lastReverted;

    bool prefixRefused = ghostOzParserValidUrlPrefixCount == prefixChecksBefore + 1 && !ghostOzParserValidUrlPrefixLast;

    assert(reverted <=> (codeless || zeroParametersHash || prefixRefused),
        "a gate bind fails exactly on no verifier code, a zero hash or a refused prefix");
}

// OZ-RV-02: publishing refuses a proof whose provider name is not four bytes long, the length of http.
rule rvOzPublishRateRefusesAProviderNotAsLongAsHttp(env e, string provider, string parameters, string context,
    bytes32 identifier, address owner, uint32 timestampS, uint32 epoch, bytes signature)
{
    setupOracleZkValidState(e);

    bool providerNotHttpLength = provider.length != 4;
    bytes proof = _OracleZkProofEncoder.encodeProof(e, provider, parameters, context, identifier, owner, timestampS,
        epoch, signature);

    _OracleZk.publishRate@withrevert(e, ghostOzCurrencyId, proof);
    bool reverted = lastReverted;

    assert(providerNotHttpLength => reverted, "a proof whose provider name is not four bytes long is refused");
}

// OZ-RV-03: registering a proof request binds it only after checking the trusted URL prefix once.
rule rvOzRegisterProofRequestRefusesUnlessItChecksTheUrlPrefix(env e, bytes32 id,
    DataTypes.RateProofRequestParams request)
{
    setupOracleZkValidState(e);

    mathint prefixChecksBefore = ghostOzParserValidUrlPrefixCount;

    _OracleZk.registerProofRequest@withrevert(e, id, request);
    bool reverted = lastReverted;

    bool prefixUnchecked = ghostOzParserValidUrlPrefixCount != prefixChecksBefore + 1;

    assert(prefixUnchecked => reverted, "a bind goes through only after the URL prefix check");
}

// OZ-RV-08: publishing refuses a proof whose URL fails the trusted prefix check.
rule rvOzPublishRateRefusesAUrlOutsideTheTrustedPrefix(env e, bytes32 id, bytes proof) {
    setupOracleZkValidState(e);

    mathint prefixChecksBefore = ghostOzParserStartsWithCount;

    _OracleZk.publishRate@withrevert(e, id, proof);
    bool reverted = lastReverted;

    bool prefixRefused = ghostOzParserStartsWithCount == prefixChecksBefore + 1 && !ghostOzParserStartsWithLast;

    assert(prefixRefused => reverted, "a proof whose URL the prefix check refuses is refused");
}

// OZ-RV-10: publishing refuses a proof whose rate field reads empty.
rule rvOzPublishRateRefusesAProofWithoutARate(env e, bytes32 id, bytes proof) {
    setupOracleZkValidState(e);

    mathint nestedReadsBefore = ghostOzParserNestedFieldCount;

    _OracleZk.publishRate@withrevert(e, id, proof);
    bool reverted = lastReverted;

    bool rateEmpty = ghostOzParserNestedFieldCount == nestedReadsBefore + 1 && ghostOzParserNestedFieldEmptyLast;

    assert(rateEmpty => reverted, "a proof whose rate field reads empty is refused");
}

// OZ-RV-11: publishing refuses a proof the verifier does not accept.
rule rvOzPublishRateRefusesAProofTheVerifierDoesNotAccept(env e, bytes proof) {
    setupOracleZkValidState(e);

    uint256 verifierCallsBefore = _ReclaimVerifierStub.calls();

    _OracleZk.publishRate@withrevert(e, ghostOzCurrencyId, proof);
    bool reverted = lastReverted;

    bool verifierAccepted = _ReclaimVerifierStub.calls() != verifierCallsBefore;

    assert(!verifierAccepted => reverted, "a proof the verifier does not accept is refused");
}

// --- access_control ---

// OZ-AC-01: only OracleGate can rebind a currency's proof request.
rule acOzOnlyTheGateRebindsAProofRequest(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_OZ(f) } {
    env eFunc;
    SETUP_OZ(e, eFunc);

    bool fromGate = e.msg.sender == _OracleZk.gate();
    address verifierBefore = ghostOzProofRequestVerifier;
    bytes32 parametersHashBefore = ghostOzProofRequestParametersHash;

    f(eFunc, args);

    address verifierAfter = ghostOzProofRequestVerifier;
    bytes32 parametersHashAfter = ghostOzProofRequestParametersHash;
    bool requestMoved = verifierAfter != verifierBefore || parametersHashAfter != parametersHashBefore;

    assert(requestMoved => fromGate, "a caller other than the gate leaves a bound request as it was");
}

// --- unit_tests, continued ---

// OZ-UT-15: registering a proof request keeps every currency's stored rate, its own included.
rule utOzRegisterProofRequestKeepsEveryStoredPrint(env e, bytes32 id, bytes32 anyId,
    DataTypes.RateProofRequestParams request)
{
    setupOracleZkValidState(e);

    uint256 rateBefore; uint64 publishedBefore;
    rateBefore, publishedBefore = _OracleZk.latestPrint(e, anyId);

    _OracleZk.registerProofRequest(e, id, request);

    uint256 rateAfter; uint64 publishedAfter;
    rateAfter, publishedAfter = _OracleZk.latestPrint(e, anyId);

    assert(rateAfter == rateBefore && publishedAfter == publishedBefore,
        "a bind or a rebind of a proof request leaves every stored print as it was");
}
