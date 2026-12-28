// A price can go live an hour past its age limit, and be charged before it is live. Own file: its models' pins.

import "setup/OracleGate_live_price_request_definitions.spec";

// ==================== Definitions ====================

// The pins on this scene's models; an override binds only in the spec a conf verifies.
override function setupOracleGateModels() {
    setupOracleGateNeighbours();
}

// ==================== Properties ====================

// OG-RC-23: a price accepted at the longest allowed age can go live one hour later.
rule rcOgAPriceAcceptedAtTheLongestAgeCanGoLiveAnHourLater(env eStart, env eAccept, env eLive) {
    setupOgABoundPriceAtTheLongestAge(eStart, eAccept, eLive);

    bool accepted; uint256 newRate; DataTypes.RejectReason reason;
    accepted, newRate, reason = _OracleGate.poke(eAccept, ghostOgCurrencyId);
    _OracleGate.poke(eLive, ghostOgCurrencyId);

    satisfy(accepted && ghostOgAcceptedRate128 == OG_NGN_FIRST_PRICE()
        && ghostOgAcceptedPublishedAt64 == OG_NGN_START()
        && ghostOgAcceptedAt64 == OG_NGN_START() + 73 * OG_ONE_HOUR(),
        "the price signed at hour 0 and accepted at hour 72 is live from hour 73");
}

// OG-RC-22: a price update can be accepted and charged while none has gone live.
rule rcOgAPriceCanBeChargedWhileNoneHasGoneLive(env eStart, env eAccept) {
    setupOgTheFirstBoundPrice(eStart, eAccept);

    bool accepted; uint256 newRate; DataTypes.RejectReason reason;
    accepted, newRate, reason = _OracleGate.poke(eAccept, ghostOgCurrencyId);

    satisfy(accepted && ghostOgMoveAccumBps64 == 46 && ghostOgAcceptedPublishedAt64 == 0
        && ghostOgAcceptedRate128 == OG_NGN_GENESIS_RATE() && ghostOgPendingRate128 == OG_NGN_FIRST_PRICE(),
        "the first price waits, 46 bps are spent and the genesis rate is still live");
}
