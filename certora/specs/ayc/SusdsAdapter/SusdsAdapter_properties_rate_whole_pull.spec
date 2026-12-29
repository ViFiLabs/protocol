// The core can withdraw the position's whole counted value, also held in whole raw units at par. Own file: its own definitions.

import "setup/SusdsAdapter_base.spec";
import "setup/SusdsAdapter_properties_rate_definitions.spec";
import "setup/SusdsAdapter_properties_rate_whole_pull_definitions.spec";

// The pins on this conf's models; an override binds only in the spec a conf verifies.
override function setupSusdsAdapterModels() {
    setupSusdsAdapterRateNeighbours();
}

// The core's pull of the position's whole counted value, over PSM3 priced at one rate per block.

// --- reachability ---

// SA-RC-08: the core can withdraw the position's whole counted value through the adapter.
rule rcAySusdsTheCoreCanWithdrawTheWholeCountedValue(env e) {
    setupBaseAYCAdapterValidState(e);

    address usdc = _SusdsAdapter.usdc();
    address core = _SusdsAdapter.metaVifi();
    uint256 value = _SusdsAdapter.valuationInUSDC(e);
    bool promised = saWholePullPocketPays(e, value, usdc, core);

    _SusdsAdapter.withdrawExact(e, value, core);

    satisfy(promised, "a pull of all the venue counts completes");
}

// SA-RC-08a: the core can pull the whole counted value of sUSDS held in whole raw units.
// NOTE: A whole raw unit is one raw USDC unit at par.
rule rcAySusdsInWholeUnitsTheCoreCanWithdrawTheWholeCountedValue(env e) {
    setupBaseAYCAdapterValidState(e);
    require(saSusdsInWholeUnits(), "SCOPE: the witness holds its sUSDS in whole raw USDC units at par");

    address usdc = _SusdsAdapter.usdc();
    address core = _SusdsAdapter.metaVifi();
    uint256 value = _SusdsAdapter.valuationInUSDC(e);
    bool promised = saWholePullPocketPays(e, value, usdc, core);

    _SusdsAdapter.withdrawExact(e, value, core);

    satisfy(promised, "held in whole units, a pull of all the venue counts completes");
}
