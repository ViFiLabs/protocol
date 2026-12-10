// The pair lane's mode setup, its zeroing cut to the fiat token conjunct: never narrower than the lane's.

import "MetaVifi_currency_multi_pair.spec";

// The lane's mode setup with the currency zeroing kept for the fiat token row only.
function setupMetaVifiCurrencyPairModeNarrowZeroing() {
    require(ghostMvCurrencyIdOne != ghostMvCurrencyIdTwo,
        "SCOPE: two distinct pinned currency ids, one per registered currency");
    require(ghostMvCurrencyIdsElements[0] == ghostMvCurrencyIdOne
        && ghostMvCurrencyIdsElements[1] == ghostMvCurrencyIdTwo,
        "SCOPE: the registered currencies are the two pinned ones, in registration order");
    require(ghostMvCurrencyIdsLength == 2
        && ghostMvCurrencyFt[ghostMvCurrencyIdsElements[0]] != 0
        && ghostMvCurrencyFt[ghostMvCurrencyIdsElements[1]] != 0,
        "TRUSTED: the factory registered the lane's two currencies through createCurrency, out of scene");
    require(forall bytes32 id. !VALID_CURRENCY(id) => ghostMvCurrencyFt[id] == 0,
        "UNSAFE: an id outside the two pinned ones is unregistered, so its fiat token row is empty");
}
