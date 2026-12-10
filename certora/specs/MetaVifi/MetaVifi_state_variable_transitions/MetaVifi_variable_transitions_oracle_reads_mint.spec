// Whether an expansion's mint asks the oracle if its rate is stale, the desk off. Own file: its read count's override.

import "MetaVifi_variable_transitions_oracle_reads.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";
import "../setup/core/MetaVifi_vault_views_nondet.spec";

// The gate's staleness formula as imported, which also counts the read; an override binds only in the verify spec.
override function ogIsStaleCVL(address gate, bytes32 currencyId, env e) returns bool {
    ghostMvStaleReads = ghostMvStaleReads + 1;
    return e.block.timestamp - ghostOgCvlAcceptedAt64[gate][currencyId] > ghostOgCvlTauStale64[gate][currencyId];
}

// MV-VT-74: an expansion with the desk off never asks the oracle whether its rate is stale.
// NOTE: Its funding rate thus comes from the served rate and the books alone; staleness alone never sets it to one.
rule vtMvADeskOffExpansionNeverAsksTheOracle(env e, bytes32 id, int256 amount, address recipient, bytes data) {
    SETUP_MV(e, e);
    require(id == ghostMvCurrencyIdOne, "SCOPE: the currency the one-currency books mirror");
    require(ghostMvOneOtcPremiumLimit128 == 0 && ghostMvOneOtcPRev128 == 0,
        "SCOPE: the desk off, whose own quote asks; the VARQ leg fills it all");
    require(ghostMvStaleReads == 0, "SAFE: the count is this call's alone");

    _MetaVifi.expansion(e, id, amount, recipient, data);

    assert(ghostMvStaleReads == 0, "the mint prices with no staleness check");
}

// MV-RC-269: with the desk off, an expansion can complete at a stale oracle with a funding rate above one.
rule rcMvAnExpansionAtAStaleOracleCanFundAboveOne(env e, bytes32 id, int256 amount, address recipient, bytes data) {
    SETUP_MV(e, e);
    require(id == ghostMvCurrencyIdOne, "SCOPE: the currency the one-currency books mirror");
    require(ghostMvOneOtcPremiumLimit128 == 0 && ghostMvOneOtcPRev128 == 0,
        "SCOPE: the desk off, whose own quote asks; the VARQ leg fills it all");
    address source = ghostMvOneCurrencyRateSource;
    bool stale = e.block.timestamp - ghostOgCvlAcceptedAt64[source][id] > ghostOgCvlTauStale64[source][id];
    uint256 lam = _MetaVifi.lambdaOf(e, id, ghostOgCvlRate256[source][id]);

    _MetaVifi.expansion(e, id, amount, recipient, data);

    satisfy(stale && to_mathint(lam) > WAD_MV_CVL(), "a stale print still prices a mint above par");
}
