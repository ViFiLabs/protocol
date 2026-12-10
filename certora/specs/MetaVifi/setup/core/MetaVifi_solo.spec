// Neighbour layer of the baseline: its one currency's neighbours as models, from the scalar mirrors.

import "../currency/MetaVifi_currency_single.spec";
import "MetaVifi_neighbours_baseline.spec";

function setupMetaVifiNeighbours() {
    setupMetaVifiCoreNeighbours();
    setupMetaVifiCurrencyNeighbours(ghostMvCurrencyIdsElements[0], ghostMvOneCurrencyFt, ghostMvOneCurrencyRt,
        ghostMvOneCurrencyRwaFiat, ghostMvOneCurrencyRateSource,
        ghostMvOneCurrencySsammKeyHooks, ghostMvOneCurrencySsammKeyCurrency0, ghostMvOneCurrencySsammKeyCurrency1,
        ghostMvOneCurrencySsammKeyFee24, ghostMvOneCurrencySsammKeyTickSpacing24,
        ghostMvOneCurrencyVpammKeyCurrency0, ghostMvOneCurrencyVpammKeyCurrency1,
        ghostMvOneCurrencyVpammKeyFee24, ghostMvOneCurrencyVpammKeyTickSpacing24, ghostMvOneCurrencyVpammKeyHooks,
        ghostMvOneCurrencyFtIsCurrency0);
    setupMetaVifiVarqNeighbours(ghostMvOneCurrencyVarqKeyHooks, ghostMvOneCurrencyVarqKeyCurrency0,
        ghostMvOneCurrencyVarqKeyCurrency1, ghostMvOneCurrencyVarqKeyFee24, ghostMvOneCurrencyVarqKeyTickSpacing24,
        ghostMvOneCurrencyVpammKeyHooks, ghostMvOneCurrencyFt);
}
