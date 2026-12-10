// Neighbour layer of the currency pair lane: each registered currency's neighbours as models, keyed by its id.

import "MetaVifi_currency_multi_pair.spec";
import "../core/MetaVifi_neighbours_baseline.spec";

// The neighbours the registered currency id names.
function setupMetaVifiKeyedNeighbours(bytes32 id) {
    setupMetaVifiCurrencyNeighbours(id, ghostMvCurrencyFt[id], ghostMvCurrencyRt[id], ghostMvCurrencyRwaFiat[id],
        ghostMvCurrencyRateSource[id],
        ghostMvCurrencySsammKeyHooks[id], ghostMvCurrencySsammKeyCurrency0[id], ghostMvCurrencySsammKeyCurrency1[id],
        ghostMvCurrencySsammKeyFee24[id], ghostMvCurrencySsammKeyTickSpacing24[id],
        ghostMvCurrencyVpammKeyCurrency0[id], ghostMvCurrencyVpammKeyCurrency1[id],
        ghostMvCurrencyVpammKeyFee24[id], ghostMvCurrencyVpammKeyTickSpacing24[id], ghostMvCurrencyVpammKeyHooks[id],
        ghostMvCurrencyFtIsCurrency0[id]);
    setupMetaVifiVarqNeighbours(ghostMvCurrencyVarqKeyHooks[id], ghostMvCurrencyVarqKeyCurrency0[id],
        ghostMvCurrencyVarqKeyCurrency1[id], ghostMvCurrencyVarqKeyFee24[id], ghostMvCurrencyVarqKeyTickSpacing24[id],
        ghostMvCurrencyVpammKeyHooks[id], ghostMvCurrencyFt[id]);
}

function setupMetaVifiNeighbours() {
    setupMetaVifiCoreNeighbours();
    setupMetaVifiKeyedNeighbours(ghostMvCurrencyIdsElements[0]);
    setupMetaVifiKeyedNeighbours(ghostMvCurrencyIdsElements[1]);
    require(ghostMvCurrencyFt[ghostMvCurrencyIdOne] != ghostMvCurrencyFt[ghostMvCurrencyIdTwo]
        && ghostMvCurrencyFt[ghostMvCurrencyIdOne] != ghostMvCurrencyRt[ghostMvCurrencyIdTwo]
        && ghostMvCurrencyRt[ghostMvCurrencyIdOne] != ghostMvCurrencyFt[ghostMvCurrencyIdTwo]
        && ghostMvCurrencyRt[ghostMvCurrencyIdOne] != ghostMvCurrencyRt[ghostMvCurrencyIdTwo],
        "TRUSTED: the factory creates both legs fresh per currency, so none is shared (ViFiFactory.createCurrency)");
    require(ghostMvCurrencyRwaFiat[ghostMvCurrencyIdTwo] != ghostMvCurrencyRt[ghostMvCurrencyIdOne]
        && ghostMvCurrencyRwaFiat[ghostMvCurrencyIdOne] != ghostMvCurrencyRt[ghostMvCurrencyIdTwo],
        "TRUSTED: no rwaFiat is the other currency's RT: an earlier RT can't seed, a later is fresh (createCurrency)");
}
