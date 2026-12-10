// With the pocket below the counted value, the venue can refuse the part the core's fund asks. Own file: its own definitions.

import "setup/SusdsAdapter_base.spec";
import "setup/SusdsAdapter_properties_rate_definitions.spec";
import "setup/SusdsAdapter_properties_rate_reverts_definitions.spec";
import "setup/SusdsAdapter_properties_rate_whole_pull_definitions.spec";
import "setup/SusdsAdapter_properties_rate_above_bound_definitions.spec";
import "setup/SusdsAdapter_properties_rate_fund_fallback_definitions.spec";

// The pins on this conf's models; an override binds only in the spec a conf verifies.
override function setupSusdsAdapterModels() {
    setupSusdsAdapterRateNeighbours();
}

// The core's first ask of the venue and its fallback, as AycLib._tryVenue makes them, over PSM3 at one rate per block:
// a part capped at the counted value and the pocket's pay, then, if the friction check refuses it, the whole value.

// --- reachability ---

// SA-RC-10: with the pocket below the counted value, the venue can refuse the part the core's fund asks.
rule rcAySusdsWithThePocketBelowTheValueTheFundsPartCanBeRefused(env e, uint256 need) {
    setupBaseAYCAdapterValidState(e);

    address usdc = _SusdsAdapter.usdc();
    address core = _SusdsAdapter.metaVifi();
    uint256 live = _SusdsAdapter.valuationInUSDC(e);
    uint256 pocketPays = _SusdsAdapter.withdrawableNow(e);
    uint256 ask = saFundAskOfTheVenue(e, need);
    bool terms = saFundAskTerms(e, ask, live, usdc, core);

    _SusdsAdapter.withdrawExact@withrevert(e, ask, core);
    bool partRefused = lastReverted;

    satisfy(terms && pocketPays < live && partRefused,
        "a part asked of a venue whose pocket holds less than it counts can be refused");
}
