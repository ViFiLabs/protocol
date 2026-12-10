// A sweep of a venue with no basis can pay the core a value above zero. Own file: its own definitions.

import "ERC4626Adapter_valid_state.spec";
import "setup/ERC4626Adapter_solo_accounting.spec";
import "setup/ERC4626Adapter_properties_basis_definitions.spec";
import "setup/ERC4626Adapter_redeem_model.spec";
import "setup/ERC4626Adapter_properties_sweep_value_definitions.spec";

// The pins on this conf's models; an override binds only in the spec a conf verifies.
override function setupERC4626AdapterModels() {
    setupERC4626AdapterAccountingNeighbours();
}

// The core's sweep of a venue with no basis whose shares are worth something, as its delisting makes it, over a vault
// that keeps its own share accounting; shares worth nothing are the dust sweep's.

// --- reachability ---

// EA-RC-06a: a sweep of an AYC venue with no basis can pay the core a value above zero.
rule rcAyASweepWithNoBasisCanPayTheCoreAValueAboveZero(env e) {
    setupBaseAYCAdapterValidState(e);
    requireASweepWithNoBasisByTheCore(e);

    address core = _ERC4626Adapter.metaVifi();
    mathint worth = grossValueOfTheAdaptersShares();

    uint256 paid = _ERC4626Adapter.sweep(e, core);

    satisfy(worth > 0 && to_mathint(paid) == worth, "the delisting's sweep can hand the core shares of some value");
}
