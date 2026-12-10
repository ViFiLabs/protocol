// Mode of the currency pair lane: both ids registered, so a call on one is read against the other's live rows.

import "MetaVifi_currency_multi.spec";

// The registry is full at the cap, so a registerCurrency that would succeed pushes a third id and is cut here; the
// genesis lane runs it.
function setupMetaVifiCurrencyMode() {
    require(ghostMvCurrencyIdOne != ghostMvCurrencyIdTwo,
        "SCOPE: two distinct pinned currency ids, one per registered currency");
    require(ghostMvCurrencyIdsElements[0] == ghostMvCurrencyIdOne
        && ghostMvCurrencyIdsElements[1] == ghostMvCurrencyIdTwo,
        "SCOPE: the registered currencies are the two pinned ones, in registration order");
    require(ghostMvCurrencyIdsLength == 2
        && ghostMvCurrencyFt[ghostMvCurrencyIdsElements[0]] != 0
        && ghostMvCurrencyFt[ghostMvCurrencyIdsElements[1]] != 0,
        "TRUSTED: the factory registered the lane's two currencies through createCurrency, out of scene");
    require(forall bytes32 id. !VALID_CURRENCY(id) => MV_CURRENCY_ROW_EMPTY(id),
        "UNSAFE: an id outside the two pinned ones is unregistered, so every per currency row of it is empty");
}
