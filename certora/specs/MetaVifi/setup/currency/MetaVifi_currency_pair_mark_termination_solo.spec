// Neighbour layer of the mark variant's pair lane, without the swap and registration neighbours it cuts.

import "MetaVifi_currency_multi_pair.spec";
import "../core/MetaVifi_neighbours.spec";

// The neighbours the registered currency id names.
function setupMetaVifiKeyedNeighbours(bytes32 id) {
    setupMetaVifiCurrencyNeighbours(id, ghostMvCurrencyFt[id], ghostMvCurrencyRt[id], ghostMvCurrencyRwaFiat[id],
        ghostMvCurrencyRateSource[id],
        ghostMvCurrencySsammKeyHooks[id], ghostMvCurrencySsammKeyCurrency0[id], ghostMvCurrencySsammKeyCurrency1[id],
        ghostMvCurrencySsammKeyFee24[id], ghostMvCurrencySsammKeyTickSpacing24[id],
        ghostMvCurrencyVpammKeyCurrency0[id], ghostMvCurrencyVpammKeyCurrency1[id],
        ghostMvCurrencyVpammKeyFee24[id], ghostMvCurrencyVpammKeyTickSpacing24[id], ghostMvCurrencyVpammKeyHooks[id],
        ghostMvCurrencyFtIsCurrency0[id]);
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
}
