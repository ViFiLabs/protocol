// Neighbour layer of the mark variant: the baseline's neighbours without the swap and registration ones it cuts.

import "../currency/MetaVifi_currency_single.spec";
import "../core/MetaVifi_neighbours.spec";

function setupMetaVifiNeighbours() {
    setupMetaVifiCoreNeighbours();
    setupMetaVifiCurrencyNeighbours(ghostMvCurrencyIdsElements[0], ghostMvOneCurrencyFt, ghostMvOneCurrencyRt,
        ghostMvOneCurrencyRwaFiat, ghostMvOneCurrencyRateSource,
        ghostMvOneCurrencySsammKeyHooks, ghostMvOneCurrencySsammKeyCurrency0, ghostMvOneCurrencySsammKeyCurrency1,
        ghostMvOneCurrencySsammKeyFee24, ghostMvOneCurrencySsammKeyTickSpacing24,
        ghostMvOneCurrencyVpammKeyCurrency0, ghostMvOneCurrencyVpammKeyCurrency1,
        ghostMvOneCurrencyVpammKeyFee24, ghostMvOneCurrencyVpammKeyTickSpacing24, ghostMvOneCurrencyVpammKeyHooks,
        ghostMvOneCurrencyFtIsCurrency0);
}
