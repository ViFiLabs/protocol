// Mode of the genesis lane: one currency registered, the second id free, the start of a second registerCurrency.

import "MetaVifi_currency_multi.spec";

// SCOPE: one symbolic unregistered id stands for any id the next registration takes; a domain element, no init_state.
persistent ghost bytes32 ghostMvGenesisCurrencyId;

// The free id is the second pinned id, so the registration's own writes land on a mirrored row; its rows other than
// the fiat token are left as they are, so nothing is assumed of them.
function setupMetaVifiCurrencyMode() {
    require(ghostMvCurrencyIdOne != ghostMvCurrencyIdTwo && ghostMvGenesisCurrencyId == ghostMvCurrencyIdTwo,
        "SCOPE: two distinct pinned currency ids, the registered one and the free one the next registration takes");
    require(ghostMvCurrencyIdsElements[0] == ghostMvCurrencyIdOne,
        "SCOPE: the registered currency is the first pinned one");
    require(ghostMvCurrencyIdsLength == 1
        && ghostMvCurrencyFt[ghostMvCurrencyIdsElements[0]] != 0,
        "TRUSTED: the factory registered the lane's one currency through createCurrency, out of scene");
    require(ghostMvCurrencyFt[ghostMvGenesisCurrencyId] == 0,
        "SCOPE: the second id is not registered yet, the state the genesis family starts from");
    require(forall bytes32 id. !VALID_CURRENCY(id) => MV_CURRENCY_ROW_EMPTY(id),
        "UNSAFE: an id outside the two pinned ones is unregistered, so every per currency row of it is empty");
}
