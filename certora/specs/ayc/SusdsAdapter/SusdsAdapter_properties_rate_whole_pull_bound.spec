// Within the premium bound, the core can pull the position's whole counted value. Own file: its own definitions.

import "setup/SusdsAdapter_base.spec";
import "setup/SusdsAdapter_properties_rate_definitions.spec";
import "setup/SusdsAdapter_properties_rate_whole_pull_definitions.spec";
import "setup/SusdsAdapter_properties_rate_whole_pull_bound_definitions.spec";

// The pins on this conf's models; an override binds only in the spec a conf verifies.
override function setupSusdsAdapterModels() {
    setupSusdsAdapterRateNeighbours();
}

// The core's pull of the position's whole counted value at a rate within the adapter's premium bound, over PSM3
// priced at one rate per block.

// --- reachability ---

// SA-RC-08b: within the premium bound, the position's whole counted value can be pulled by the core.
rule rcAySusdsWithinThePremiumBoundTheCoreCanWithdrawTheWholeCountedValue(env e) {
    setupBaseAYCAdapterValidState(e);
    require(saWholePullRateWithinThePremiumBound(e),
        "SCOPE: the witness is priced within the adapter's premium bound");

    address usdc = _SusdsAdapter.usdc();
    address core = _SusdsAdapter.metaVifi();
    uint256 value = _SusdsAdapter.valuationInUSDC(e);
    bool promised = saWholePullPocketPays(e, value, usdc, core);

    _SusdsAdapter.withdrawExact(e, value, core);

    satisfy(promised, "inside the bound, a pull of all the venue counts completes");
}
