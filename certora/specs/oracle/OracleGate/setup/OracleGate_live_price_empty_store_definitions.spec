// NGN from before its registration: the gate's row and OracleZk's store empty, one price stored after the first bind.

import "OracleGate_live_price_request_definitions.spec";

// ==================== Definitions ====================

// The gate's row of a currency nobody has registered: every field zero and no reset approved.
function requireOgNgnNeverRegistered(env eStart) {
    require(ghostOgAcceptedRate128 == 0 && ghostOgAcceptedAt64 == 0 && ghostOgAcceptedPublishedAt64 == 0
        && ghostOgWindowEnd64 == 0 && ghostOgMoveAccumBps64 == 0,
        "SCOPE: before the registration the currency has no rate, no clock and no spent move");
    require(ghostOgGuardBandBps64 == 0 && ghostOgGuardMoveBudgetBps64 == 0 && ghostOgGuardTauO64 == 0
        && ghostOgGuardTauM64 == 0 && ghostOgGuardTauStale64 == 0,
        "SCOPE: before the registration the currency has no limits");
    require(ghostOgPendingRate128 == 0 && ghostOgPendingDeadline64 == 0 && ghostOgPendingPublishedAt64 == 0
        && ghostOgPendingChargeWindowEnd64 == 0 && ghostOgPendingChargeBps32 == 0,
        "SCOPE: before the registration no price waits");
    DataTypes.OracleGateState row = _OracleGate.currencyState(eStart, ghostOgCurrencyId);
    DataTypes.OracleResetApproval approval = _OracleGate.resetApproval(eStart, ghostOgCurrencyId);
    require(!row.pendingReset && approval.minPrint == 0 && approval.maxPrint == 0 && approval.approvedAt == 0,
        "SCOPE: before the registration no reset waits and none is approved");
}

// OracleZk's store of the same currency: a request comes only through the gate's bind, a price only after one.
function requireOgNgnStoreEmpty() {
    address zk = _OracleGate.zk();
    require(ghostOzCvlProofRequestVerifier[zk][ghostOgCurrencyId] == 0
        && ghostOzCvlProofRequestParametersHash[zk][ghostOgCurrencyId] == to_bytes32(0)
        && ghostOzCvlRegisterCount[zk][ghostOgCurrencyId] == 0,
        "SCOPE: before the registration OracleZk holds no request and none was ever bound");
    require(ghostOzCvlPrintRate256[zk][ghostOgCurrencyId] == 0
        && ghostOzCvlPrintPublishedAt64[zk][ghostOgCurrencyId] == 0,
        "SCOPE: before the registration OracleZk holds no price");
}

// The first real bind of the proof request into the empty store, in the registration's own block.
function bindOgNgnRequestIntoTheEmptyStore(env eStart) {
    address zk = _OracleGate.zk();
    DataTypes.RateProofRequestParams request;
    require(to_mathint(_OracleGate) > 65535, "TRUSTED: the gate is a deployed contract, not a precompile");
    require(OG_PLAIN_ADDRESS(zk) && OG_PLAIN_ADDRESS(request.verifier) && request.verifier != zk,
        "TRUSTED: OracleZk and the proof verifier are two deployed contracts, neither of them a precompile");
    require(request.parametersHash != to_bytes32(0), "SCOPE: the request names a parameters hash, as OracleZk demands");
    pinOgNgnSource(request);
    _OracleGate.bindProofRequest(eStart, ghostOgCurrencyId, request);
}

// OracleZk stores the first price, signed the given number of hours after the registration.
function storeOgNgnFirstPrice(mathint signedAfterHours) {
    address zk = _OracleGate.zk();
    ghostOzCvlPrintRate256[zk][ghostOgCurrencyId] = OG_NGN_FIRST_PRICE();
    ghostOzCvlPrintPublishedAt64[zk][ghostOgCurrencyId] =
        assert_uint64(OG_NGN_START() + signedAfterHours * OG_ONE_HOUR());
}

// The registration, the retune and the bind, then the price signed at hour 0 and the blocks of hours 72 and 73.
function setupOgAStoredPriceAtTheLongestAge(env eStart, env eAccept, env eLive) {
    requireOgNgnNeverRegistered(eStart);
    requireOgNgnStoreEmpty();
    registerOgNgn(eStart);
    raiseOgNgnAgeToTheLongest(eStart);
    bindOgNgnRequestIntoTheEmptyStore(eStart);
    storeOgNgnFirstPrice(0);
    pinOgNgnBlock(eAccept, 72);
    pinOgNgnBlock(eLive, 73);
    pinOgNgnCaller(eStart);
    pinOgNgnCaller(eAccept);
    pinOgNgnCaller(eLive);
}

// The registration and the bind, then the first price signed and sent one hour later.
function setupOgTheFirstStoredPrice(env eStart, env eAccept) {
    requireOgNgnNeverRegistered(eStart);
    requireOgNgnStoreEmpty();
    registerOgNgn(eStart);
    bindOgNgnRequestIntoTheEmptyStore(eStart);
    storeOgNgnFirstPrice(1);
    pinOgNgnBlock(eAccept, 1);
    pinOgNgnCaller(eStart);
    pinOgNgnCaller(eAccept);
}
