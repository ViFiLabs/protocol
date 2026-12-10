// Neighbour layer of the genesis lane: the registered currency's neighbours from the keyed mirrors of its id.

import "MetaVifi_currency_multi_genesis.spec";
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
}

// The start state of the lane: the floor, the one registered currency with the second id free, and its neighbours.
function setupMetaVifiCurrencyGenesis(env e) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();
}

// The seed the factory reports for the new currency id: the Issuer's fiat of its genesis g, and the rwaFiat pairing it
// at the scale the currency's ssAMM hook froze for the rwaFiat leg.
function setupMetaVifiGenesisSeed(bytes32 id, DataTypes.Currency c, GenesisMath.Genesis g) {
    address h = c.ssammKey.hooks;
    address leg0 = c.ssammKey.currency0;
    mathint rwaScale = leg0 == c.rwaFiat ? ghostSsCvlWadScale064[h] : ghostSsCvlWadScale164[h];
    requireSeedAmountsViFiFactoryCVL(id, g, require_uint256(rwaScale));
}
