// A pull of at least the value that zeroes the basis leaves no sUSDS of value, or can leave some. Own file: by topic only.

import "setup/SusdsAdapter_base.spec";
import "setup/SusdsAdapter_properties_rate_definitions.spec";

// The pins on this conf's models; an override binds only in the spec a conf verifies.
override function setupSusdsAdapterModels() {
    setupSusdsAdapterRateNeighbours();
}

// --- unit_tests ---

// SA-UT-10: a pull of at least the sUSDS venue's valuation that zeroes its basis leaves no sUSDS of value.
rule utAySusdsAPullThatZeroesTheBasisLeavesNoSusdsOfValue(env e, uint256 usdcOut, address to) {
    setupBaseAYCAdapterValidState(e);
    requireASusdsPullOfAtLeastTheValuation(e, usdcOut);

    _SusdsAdapter.withdrawExact(e, usdcOut, to);
    mathint grossAfter = grossValueOfTheAdaptersSusds(e);

    assert(ghostAyPrincipal256 == 0 => grossAfter == 0,
        "the sUSDS left once the basis is cut to zero is worth nothing at PSM3's rate");
}

// --- reachability ---

// SA-RC-07: a pull of at least the sUSDS venue's valuation can zero its basis while its sUSDS keeps value.
rule rcAySusdsAPullThatZeroesTheBasisCanLeaveTheSusdsValue(env e, uint256 usdcOut, address to) {
    setupBaseAYCAdapterValidState(e);
    requireASusdsPullOfAtLeastTheValuation(e, usdcOut);

    _SusdsAdapter.withdrawExact(e, usdcOut, to);
    mathint grossAfter = grossValueOfTheAdaptersSusds(e);

    satisfy(ghostAyPrincipal256 == 0 && grossAfter > 0,
        "the basis can reach zero while the sUSDS left still holds value at PSM3's rate");
}
