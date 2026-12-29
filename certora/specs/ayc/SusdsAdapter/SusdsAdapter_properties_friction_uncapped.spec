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

// --- high_level ---

// SA-HL-17: above the ceiling, pulls leave at least the counted value less payout and two units.
// NOTE: What is left is read as the venue's whole value, the part above the gain ceiling too.
rule hlAySusdsAPullAboveTheCeilingKeepsTheBookedValueLessItsUsdcAndTwoUnits(env e, uint256 usdcOut, address to) {
    setupBaseAYCAdapterValidState(e);
    uint256 valueBefore = _SusdsAdapter.valuationInUSDC(e);
    require(valueBefore > 0 && to_mathint(valueBefore) < susdsUncappedValueAyCVL(e),
        "SCOPE: a start above the gain ceiling, where the valuation is capped");

    _SusdsAdapter.withdrawExact(e, usdcOut, to);

    assert(susdsUncappedValueAyCVL(e) >= valueBefore - usdcOut - 2,
        "the pull leaves the venue's whole value at least its booked value less the USDC paid and two units");
}

// --- reachability ---

// SA-RC-15: above the ceiling, a pull can spend over two raw units more than it pays.
// NOTE: The spend is read on the venue's whole value, the part above the gain ceiling too.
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
