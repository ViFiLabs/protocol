// The sUSDS adapter reports as its price time the rho its rate provider relays. Own file: its own PSM3 model.

import "SusdsAdapter_valid_state.spec";
import "../../shared/models/PSM3_cvl.spec";
import "setup/SusdsAdapter_price_time_definitions.spec";

// --- unit_tests ---

// AY-UT-17: SusdsAdapter reports as its price time the rho its rate provider relays.
rule utAySusdsReportsTheRateProvidersRhoAsItsPriceTime(env e) {
    setupBaseAYCAdapterValidState(e);

    uint256 updatedAt = _SusdsAdapter.priceUpdatedAt(e);

    assert(to_mathint(updatedAt) == to_mathint(ghostAyRho256),
        "the adapter passes on the rho its rate provider relays");
}
