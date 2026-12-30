// NGN from its registration at 00:00: a price at 12:00, a rebind at 12:30, and at 12:40 the same proof or a later one.

import "OracleGate_live_price_points_definitions.spec";

// The price's signed time, 11:55.
definition OG_REBIND_POINT_SIGNED() returns mathint = OG_NGN_START() + 42900;

// The signed time of a new proof of the same price, 12:35, five minutes after the rebind.
definition OG_REBIND_POINT_SIGNED_LATER() returns mathint = OG_NGN_START() + 45300;

// The three blocks after the registration: 12:00, 12:30 and 12:40.
definition OG_REBIND_POINT_FIRST() returns mathint = OG_NGN_START() + 43200;
definition OG_REBIND_POINT_REBIND() returns mathint = OG_NGN_START() + 45000;
definition OG_REBIND_POINT_SECOND() returns mathint = OG_NGN_START() + 45600;

// A block of the example.
function pinOgRebindPointBlock(env e, mathint time) {
    setupOracleGateCore(e);
    require(e.block.timestamp == time, "SCOPE: the block's time in the example");
}

// The source fields of a proof request, as NGN's file gives them.
function pinOgNgnSource(DataTypes.RateProofRequestParams request) {
    // (config: config/ngn.config.toml zk_oracle.max_source_age)
    require(request.dateFormat == DataTypes.SourceDateFormat.MonthNameDayYear && request.maxSourceAge == 691200,
        "SCOPE: NGN's date format, the month's name first, and its oldest source age of 8 days");
    require(request.trustedUrlPrefix.length == 23,
        "UNSAFE: the URL prefix has the length of NGN's, its bytes are free");
}

// The real registration and first bind, the one price OracleZk then holds, and the three later blocks.
function setupOgAPriceBeforeARebind(env eStart, env eFirst, env eRebind, env eSecond,
    DataTypes.RateProofRequestParams request, DataTypes.RateProofRequestParams requestAgain) {
    require(request.verifier != 0 && request.parametersHash != to_bytes32(0),
        "SCOPE: the request names a verifier and a parameters hash, as OracleZk demands");
    require(requestAgain.verifier == request.verifier && requestAgain.parametersHash == request.parametersHash,
        "SCOPE: the rebind keeps the verifier and the parameters hash, so the old proof still fits");
    pinOgNgnSource(request);
    pinOgNgnSource(requestAgain);
    registerOgNgn(eStart);
    _OracleGate.bindProofRequest(eStart, ghostOgCurrencyId, request);
    require(ogPrintRate() == OG_NGN_FIRST_PRICE() && ogPrintPublishedAt() == OG_REBIND_POINT_SIGNED(),
        "SCOPE: the one price published before the rebind, inside the 10% band of the genesis rate");
    pinOgRebindPointBlock(eFirst, OG_REBIND_POINT_FIRST());
    pinOgRebindPointBlock(eRebind, OG_REBIND_POINT_REBIND());
    pinOgRebindPointBlock(eSecond, OG_REBIND_POINT_SECOND());
}

// The real rebind, and what OracleZk does around it: the bind deletes the stored print, and the same proof sent again
// is stored only when it was signed after the gate's floor, which a print the rebind dropped still sets.
function rebindOgAndPublishTheSamePriceAgain(env eRebind, env eSecond, DataTypes.RateProofRequestParams requestAgain) {
    address zk = _OracleGate.zk();
    uint256 rate = ghostOzCvlPrintRate256[zk][ghostOgCurrencyId];
    uint64 signedAt = ghostOzCvlPrintPublishedAt64[zk][ghostOgCurrencyId];

    _OracleGate.bindProofRequest(eRebind, ghostOgCurrencyId, requestAgain);
    ghostOzCvlPrintRate256[zk][ghostOgCurrencyId] = 0;
    ghostOzCvlPrintPublishedAt64[zk][ghostOgCurrencyId] = 0;

    if (signedAt > _OracleGate.lastAcceptedPublishedAt(eSecond, ghostOgCurrencyId)) {
        ghostOzCvlPrintRate256[zk][ghostOgCurrencyId] = rate;
        ghostOzCvlPrintPublishedAt64[zk][ghostOgCurrencyId] = signedAt;
    }
}

// The real rebind, and what OracleZk does around it: the bind deletes the stored print, and a new proof, signed after
// the rebind, is stored only when it was signed after the gate's floor.
function rebindOgAndPublishAPriceSignedLater(env eRebind, env eSecond, DataTypes.RateProofRequestParams requestAgain) {
    address zk = _OracleGate.zk();
    uint64 signedAt;
    require(to_mathint(signedAt) == OG_REBIND_POINT_SIGNED_LATER(), "SCOPE: the signed time of the one new proof");

    _OracleGate.bindProofRequest(eRebind, ghostOgCurrencyId, requestAgain);
    ghostOzCvlPrintRate256[zk][ghostOgCurrencyId] = 0;
    ghostOzCvlPrintPublishedAt64[zk][ghostOgCurrencyId] = 0;

    if (signedAt > _OracleGate.lastAcceptedPublishedAt(eSecond, ghostOgCurrencyId)) {
        ghostOzCvlPrintRate256[zk][ghostOgCurrencyId] = OG_NGN_FIRST_PRICE();
        ghostOzCvlPrintPublishedAt64[zk][ghostOgCurrencyId] = signedAt;
    }
}
