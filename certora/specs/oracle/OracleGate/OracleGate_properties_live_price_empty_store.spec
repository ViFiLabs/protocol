// When a price goes live against its signed time and its charge, from an empty OracleZk. Own file: expected to fail.

import "setup/OracleGate_live_price_empty_store_definitions.spec";

// ==================== Properties ====================

// OG-HL-31: a price goes live no later than the longest allowed age after its signed time.
// UNSAFE: one currency from its registration, one price signed at hour 0, accepted at hour 72.
rule hlOgAPriceGoesLiveWithinTheLongestAgeOfItsSignedTime(env eStart, env eAccept, env eLive) {
    setupOgAStoredPriceAtTheLongestAge(eStart, eAccept, eLive);

    _OracleGate.poke(eAccept, ghostOgCurrencyId);
    _OracleGate.poke(eLive, ghostOgCurrencyId);

    assert(ghostOgAcceptedPublishedAt64 != 0
        => ghostOgAcceptedAt64 <= ghostOgAcceptedPublishedAt64 + _OracleGate.TAU_O_MAX(),
        "the live price went live within the longest allowed age of its signed time");
}

// OG-HL-30: a window's moves are spent only after a price update has gone live.
// UNSAFE: one currency from its registration and its first price, sent one hour later.
rule hlOgMovesAreSpentOnlyAfterAPriceHasGoneLive(env eStart, env eAccept) {
    setupOgTheFirstStoredPrice(eStart, eAccept);

    _OracleGate.poke(eAccept, ghostOgCurrencyId);

    assert(ghostOgMoveAccumBps64 != 0 => ghostOgAcceptedPublishedAt64 != 0,
        "moves are spent only once a price update is live");
}
