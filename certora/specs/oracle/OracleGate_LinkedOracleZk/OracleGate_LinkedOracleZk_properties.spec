// Gate and OracleZk: the guard stays, publications need a registered currency, and each step can happen. Own file: by topic only.

import "setup/OracleGate_LinkedOracleZk_base.spec";
import "OracleGate_LinkedOracleZk_valid_state.spec";

// --- variable_transitions ---

// GZ-VT-01: no OracleZk call moves the guard the gate keeps for a currency.
rule vtGzNoOracleZkDoorMovesTheGuard(env e, method f, calldataarg args)
filtered { f -> f.contract == _OracleZk && !EXCLUDED_FUNCTION_GZ(f) } {
    env eFunc;
    SETUP_GZ(e, eFunc);
    requireOracleGateLinkedOracleZkInvariants(e);

    mathint bandBefore = ghostOgGuardBandBps64;
    mathint budgetBefore = ghostOgGuardMoveBudgetBps64;
    mathint tauOBefore = ghostOgGuardTauO64;
    mathint tauMBefore = ghostOgGuardTauM64;
    mathint tauStaleBefore = ghostOgGuardTauStale64;

    f(eFunc, args);

    bool guardKept = ghostOgGuardBandBps64 == bandBefore && ghostOgGuardMoveBudgetBps64 == budgetBefore
        && ghostOgGuardTauO64 == tauOBefore && ghostOgGuardTauM64 == tauMBefore
        && ghostOgGuardTauStale64 == tauStaleBefore;

    assert(guardKept, "no door of OracleZk moves the gate's guard");
}

// --- high_level ---

// GZ-HL-01: a publication goes through only for a currency the gate registered, or the gate rolls it back.
rule hlGzAPublicationStandsOnlyForACurrencyTheGateRegistered(env e, bytes proof) {
    setupOracleGateLinkedOracleZkCore(e);
    setupOracleZk(e);
    requireOracleGateLinkedOracleZkInvariants(e);

    bool registered = ghostOgAcceptedRate128 != 0;

    _OracleZk.publishRate(e, ghostOzCurrencyId, proof);

    assert(registered, "a publication stands only for a currency the gate registered");
}

// --- reachability ---

// GZ-RC-01: anyone can have the gate accept the rate its OracleZk holds for the registered currency.
rule rcGzPokeCanAcceptThePrintOracleZkHolds(env e) {
    setupOracleGateLinkedOracleZkValidState(e);

    uint256 printRate; uint64 printPublishedAt;
    printRate, printPublishedAt = _OracleZk.latestPrint(e, ghostOgCurrencyId);

    bool accepted; uint256 newRate; DataTypes.RejectReason reason;
    accepted, newRate, reason = _OracleGate.poke(e, ghostOgCurrencyId);

    satisfy(newRate == printRate && printRate != 0, "the gate can accept the print OracleZk holds");
}

// GZ-RC-02: the governance can register a new currency and bind it through the gate to a new OracleZk verifier.
rule rcGzANewCurrencyCanBeRegisteredAndBoundInOracleZk(env e, bytes32 id, uint256 genesisRate,
    DataTypes.OracleGuardParams limits, DataTypes.RateProofRequestParams request)
{
    setupOracleGateLinkedOracleZkValidState(e);

    address verifierBefore; string prefixBefore; bytes32 parametersHashBefore;
    verifierBefore, prefixBefore, parametersHashBefore = _OracleZk.proofRequests(e, id);

    _OracleGate.registerCurrency(e, id, genesisRate, limits);
    _OracleGate.bindProofRequest(e, id, request);

    address verifierAfter; string prefixAfter; bytes32 parametersHashAfter;
    verifierAfter, prefixAfter, parametersHashAfter = _OracleZk.proofRequests(e, id);

    satisfy(verifierAfter != verifierBefore, "a newly registered currency can be bound to a verifier in OracleZk");
}

// GZ-RC-03: the governance can give the registered currency new OracleZk request parameters through the gate.
rule rcGzABindThroughTheGateMovesTheRequestParametersInOracleZk(env e, DataTypes.RateProofRequestParams request) {
    setupOracleGateLinkedOracleZkValidState(e);

    address verifierBefore; string prefixBefore; bytes32 parametersHashBefore;
    verifierBefore, prefixBefore, parametersHashBefore = _OracleZk.proofRequests(e, ghostOgCurrencyId);

    _OracleGate.bindProofRequest(e, ghostOgCurrencyId, request);

    address verifierAfter; string prefixAfter; bytes32 parametersHashAfter;
    verifierAfter, prefixAfter, parametersHashAfter = _OracleZk.proofRequests(e, ghostOgCurrencyId);

    satisfy(parametersHashAfter != parametersHashBefore,
        "a bind through the gate can name new request parameters in OracleZk");
}

// GZ-RC-04: a proof can be published through OracleZk at the currency the gate registered and bound.
rule rcGzAProofCanBePublishedAtTheBoundCurrency(env e, bytes proof) {
    setupOracleGateLinkedOracleZkValidState(e);

    mathint parsesBefore = ghostOzParserParseRateCount;

    _OracleZk.publishRate(e, ghostOzCurrencyId, proof);

    satisfy(ghostOzParserParseRateCount == parsesBefore + 1,
        "a proof is published at the bound currency, poking the gate");
}

// GZ-RC-05: a publication goes through even when the gate rejects its rate.
rule rcGzAPublicationStandsWhileTheGateRejectsItsPrint(env e, bytes proof) {
    setupOracleGateLinkedOracleZkValidState(e);

    _OracleZk.publishRate(e, ghostOzCurrencyId, proof);

    satisfy(ghostOgAcceptedPublishedAt64 != ghostOzPrintPublishedAt64, "a print the gate rejects stays published");
}
