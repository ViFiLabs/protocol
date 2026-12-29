// The sUSDS left after a pull of the whole valuation. Own file: new rules only.

import "setup/SusdsAdapter_base.spec";
import "setup/SusdsAdapter_properties_rate_definitions.spec";

// The pins on this conf's models; an override binds only in the spec a conf verifies.
override function setupSusdsAdapterModels() {
    setupSusdsAdapterRateNeighbours();
}

// --- high_level ---

// SA-HL-13b: with a basis, pulling the valuation or more leaves at most the value above it.
rule hlAySusdsAPullOfTheValuationLeavesAtMostTheValueAboveIt(env e, uint256 usdcOut, address to) {
    setupBaseAYCAdapterValidState(e);
    requireASusdsPullOfAtLeastTheValuation(e, usdcOut);
    bool basis = ghostAyPrincipal256 > 0;
    mathint grossBefore = grossValueOfTheAdaptersSusds(e);
    mathint valuationBefore = _SusdsAdapter.valuationInUSDC(e);

    _SusdsAdapter.withdrawExact(e, usdcOut, to);
    mathint grossAfter = grossValueOfTheAdaptersSusds(e);

    assert(basis => grossAfter <= grossBefore - valuationBefore,
        "the sUSDS left is worth at most the value the valuation did not count");
}
