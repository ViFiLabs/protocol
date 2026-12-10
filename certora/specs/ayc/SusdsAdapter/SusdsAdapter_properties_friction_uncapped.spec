// Above the ceiling, a pull keeps the whole value at least the capped value, and can cost over two units. Own file: its own definitions.

import "setup/SusdsAdapter_base.spec";
import "setup/SusdsAdapter_properties_rate_definitions.spec";
import "setup/SusdsAdapter_properties_friction_uncapped_definitions.spec";

// The pins on this conf's models; an override binds only in the spec a conf verifies.
override function setupSusdsAdapterModels() {
    setupSusdsAdapterRateNeighbours();
}

// The adapter's exact withdrawal over PSM3 at one rate per block, from a start above the gain ceiling, read against
// the venue's whole value as well as its capped valuation.

// --- unit_tests ---

// SA-UT-14: from a start above the gain ceiling, a sUSDS pull leaves the venue's whole value at least its capped value
// before, less the USDC it pays and two raw units.
rule utAySusdsAPullAboveTheCeilingKeepsTheBookedValueLessItsUsdcAndTwoUnits(env e, uint256 usdcOut, address to) {
    setupBaseAYCAdapterValidState(e);
    uint256 valueBefore = _SusdsAdapter.valuationInUSDC(e);
    require(valueBefore > 0 && to_mathint(valueBefore) < susdsUncappedValueAyCVL(e),
        "SCOPE: a start above the gain ceiling, where the valuation is capped");

    _SusdsAdapter.withdrawExact(e, usdcOut, to);

    assert(susdsUncappedValueAyCVL(e) >= valueBefore - usdcOut - 2,
        "the pull leaves the venue's whole value at least its booked value less the USDC paid and two units");
}

// --- reachability ---

// SA-RC-15: from a start above the gain ceiling, a sUSDS pull can spend more than two raw units of the venue's whole
// value above the USDC it pays.
rule rcAySusdsAPullAboveTheCeilingCanSpendMoreThanTwoUnitsOverItsUsdc(env e, uint256 usdcOut, address to) {
    setupBaseAYCAdapterValidState(e);
    uint256 valueBefore = _SusdsAdapter.valuationInUSDC(e);
    mathint uncappedBefore = susdsUncappedValueAyCVL(e);
    require(valueBefore > 0 && to_mathint(valueBefore) < uncappedBefore,
        "SCOPE: a start above the gain ceiling, where the valuation is capped");

    _SusdsAdapter.withdrawExact(e, usdcOut, to);

    satisfy(uncappedBefore - susdsUncappedValueAyCVL(e) > usdcOut + 2,
        "a pull above the ceiling can spend more than two units over the USDC it pays");
}
