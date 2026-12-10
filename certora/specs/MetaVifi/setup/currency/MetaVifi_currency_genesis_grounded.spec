// The genesis lane's start state without its zeroing forall, which the keyed hooks enforce per read; never narrower.

import "MetaVifi_currency_genesis_solo.spec";

// The lane's mode setup less the currency zeroing.
function setupMetaVifiCurrencyGenesisModeUnzeroed() {
    require(ghostMvCurrencyIdOne != ghostMvCurrencyIdTwo && ghostMvGenesisCurrencyId == ghostMvCurrencyIdTwo,
        "SCOPE: two distinct pinned currency ids, the registered one and the free one the next registration takes");
    require(ghostMvCurrencyIdsElements[0] == ghostMvCurrencyIdOne,
        "SCOPE: the registered currency is the first pinned one");
    require(ghostMvCurrencyIdsLength == 1
        && ghostMvCurrencyFt[ghostMvCurrencyIdsElements[0]] != 0,
        "TRUSTED: the factory registered the lane's one currency through createCurrency, out of scene");
    require(ghostMvCurrencyFt[ghostMvGenesisCurrencyId] == 0,
        "SCOPE: the second id is not registered yet, the state the genesis family starts from");
}

// The lane's start state less the currency zeroing; every other call as setupMetaVifiCurrencyGenesis makes it.
function setupMetaVifiCurrencyGenesisUnzeroed(env e) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyGenesisModeUnzeroed();
    setupMetaVifiNeighbours();
}

// The lane's zeroing at one id, the instance of its forall at that id.
function requireMetaVifiCurrencyRowEmptyUnlessPinned(bytes32 id) {
    require(!VALID_CURRENCY(id) => MV_CURRENCY_ROW_EMPTY(id),
        "UNSAFE: an id outside the two pinned ones is unregistered, so every per currency row of it is empty");
}
