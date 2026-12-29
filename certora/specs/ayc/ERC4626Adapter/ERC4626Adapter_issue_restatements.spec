// The shares left after a pull of the whole valuation. Own file: new rules only.

import "ERC4626Adapter_valid_state.spec";
import "setup/ERC4626Adapter_solo_accounting.spec";
import "setup/ERC4626Adapter_properties_basis_definitions.spec";

// The pins on this conf's models; an override binds only in the spec a conf verifies.
override function setupERC4626AdapterModels() {
    setupERC4626AdapterAccountingNeighbours();
}

// --- high_level ---

// EA-HL-14b: with a basis, pulling the valuation or more leaves at most the value above it.
rule hlAyAPullOfTheValuationLeavesSharesWorthAtMostTheValueAboveIt(env e, uint256 usdcOut, address to) {
    setupBaseAYCAdapterValidState(e);
    requireAPullOfAtLeastTheValuation(e, usdcOut);
    bool basis = ghostAyPrincipal256 > 0;
    mathint grossBefore = grossValueOfTheAdaptersShares();
    mathint valuationBefore = _ERC4626Adapter.valuationInUSDC(e);

    _ERC4626Adapter.withdrawExact(e, usdcOut, to);
    mathint grossAfter = grossValueOfTheAdaptersShares();

    assert(basis => grossAfter <= grossBefore - valuationBefore,
        "the shares left are worth at most the value the valuation did not count");
}
