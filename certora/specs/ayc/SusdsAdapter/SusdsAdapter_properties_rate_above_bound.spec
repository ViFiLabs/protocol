// A pull of the whole counted value consumes exactly the USDC it pays. Own file: its own definitions.

import "setup/SusdsAdapter_base.spec";
import "setup/SusdsAdapter_properties_rate_definitions.spec";
import "setup/SusdsAdapter_properties_rate_reverts_definitions.spec";
import "setup/SusdsAdapter_properties_rate_above_bound_definitions.spec";

// The pins on this conf's models; an override binds only in the spec a conf verifies.
override function setupSusdsAdapterModels() {
    setupSusdsAdapterRateNeighbours();
}

// The core's pulls past the adapter's premium bound, over PSM3 priced at one rate per block: a part pull may be
// refused for its friction above twice par, and the pull of the whole counted value costs the venue only its pay.

// --- high_level ---

// SA-HL-16: a pull of the whole counted value consumes exactly the USDC it pays.
rule hlAySusdsAWholePullConsumesExactlyItsPay(env e) {
    setupBaseAYCAdapterValidState(e);

    address core = _SusdsAdapter.metaVifi();
    uint256 value = _SusdsAdapter.valuationInUSDC(e);

    uint256 consumed = _SusdsAdapter.withdrawExact(e, value, core);

    assert(consumed == value, "the whole pull costs the venue exactly the USDC it pays");
}
