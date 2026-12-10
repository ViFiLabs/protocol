// The core can withdraw the pocket's pay up to the position's value through the adapter. Own file: its own PSM3 model.

import "setup/SusdsAdapter_base.spec";
import "SusdsAdapter_valid_state.spec";
import "setup/SusdsAdapter_solo.spec";
import "setup/SusdsAdapter_properties_capacity_definitions.spec";

// The pins on this scene's models; an override binds only in the spec a conf verifies.
override function setupSusdsAdapterModels() {
    setupSusdsAdapterNeighbours();
}

// The core's withdrawal of what PSM3's pocket can pay, up to the position's value: the most the core's venue loop asks
// of this venue, since it caps a pull by the venue's value before its report.

// --- reachability ---

// SA-RC-06: the core can withdraw the pocket's pay up to the position's value through the adapter.
rule rcAySusdsTheCoreCanWithdrawThePocketsPayUpToTheValue(env e) {
    setupBaseAYCAdapterValidState(e);

    address usdc = _SusdsAdapter.usdc();
    address core = _SusdsAdapter.metaVifi();
    uint256 amount = saPocketPayUpToTheValue(e);
    bool promised = saWithdrawalPromised(e, amount, usdc, core);

    _SusdsAdapter.withdrawExact(e, amount, core);

    satisfy(promised, "a withdrawal of the capped pocket pay completes");
}
