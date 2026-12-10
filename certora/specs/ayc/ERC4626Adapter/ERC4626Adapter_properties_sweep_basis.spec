// A sweep of a venue that still carries a basis is refused, and the core's sweep can be refused. Own file: its own redeem model.

import "ERC4626Adapter_valid_state.spec";
import "setup/ERC4626Adapter_solo_accounting.spec";
import "setup/ERC4626Adapter_redeem_model.spec";

// The pins on this conf's models; an override binds only in the spec a conf verifies.
override function setupERC4626AdapterModels() {
    setupERC4626AdapterAccountingNeighbours();
}

// The sweep's refusal of a venue that still carries a basis, over a vault that keeps its own share accounting.

// --- reverts ---

// EA-RV-03: a sweep of an AYC venue that still carries a basis is refused.
rule rvAyASweepOfAVenueWithABasisIsRefused(env e, address to) {
    setupBaseAYCAdapterValidState(e);
    bool carriesABasis = ghostAyPrincipal256 > 0;

    _ERC4626Adapter.sweep@withrevert(e, to);
    bool refused = lastReverted;

    assert(carriesABasis => refused, "the adapter will not sweep a venue whose basis is not yet zero");
}

// --- reachability ---

// EA-RC-10: the core's sweep of an AYC venue can be refused while the venue carries a basis.
rule rcAyTheCoresSweepOfAVenueWithABasisCanBeRefused(env e) {
    setupBaseAYCAdapterValidState(e);
    address core = _ERC4626Adapter.metaVifi();
    bool carriesABasis = ghostAyPrincipal256 > 0;

    _ERC4626Adapter.sweep@withrevert(e, core);
    bool refused = lastReverted;

    satisfy(e.msg.sender == core && carriesABasis && refused, "the core's sweep meets the basis refusal");
}
