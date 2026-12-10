// A sweep of the sUSDS venue that still carries a basis is refused, and the core's sweep can be refused. Own file: by topic only.

import "setup/SusdsAdapter_base.spec";
import "setup/SusdsAdapter_properties_rate_definitions.spec";

// The pins on this conf's models; an override binds only in the spec a conf verifies.
override function setupSusdsAdapterModels() {
    setupSusdsAdapterRateNeighbours();
}

// The sweep's refusal of an sUSDS venue that still carries a basis, over PSM3 priced at one rate per block.

// --- reverts ---

// SA-RV-05: a sweep of the sUSDS venue that still carries a basis is refused.
rule rvAySusdsASweepOfAVenueWithABasisIsRefused(env e, address to) {
    setupBaseAYCAdapterValidState(e);
    bool carriesABasis = ghostAyPrincipal256 > 0;

    _SusdsAdapter.sweep@withrevert(e, to);
    bool refused = lastReverted;

    assert(carriesABasis => refused, "the adapter will not sweep a venue whose basis is not yet zero");
}

// --- reachability ---

// SA-RC-11: the core's sweep of the sUSDS venue can be refused while the venue carries a basis.
rule rcAySusdsTheCoresSweepOfAVenueWithABasisCanBeRefused(env e) {
    setupBaseAYCAdapterValidState(e);
    address core = _SusdsAdapter.metaVifi();
    bool carriesABasis = ghostAyPrincipal256 > 0;

    _SusdsAdapter.sweep@withrevert(e, core);
    bool refused = lastReverted;

    satisfy(e.msg.sender == core && carriesABasis && refused, "the core's sweep meets the basis refusal");
}
