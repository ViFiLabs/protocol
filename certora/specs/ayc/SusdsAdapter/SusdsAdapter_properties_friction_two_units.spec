// An exact withdrawal consumes at most its USDC plus two raw units, or can consume more than its USDC. Own file: by topic only.

import "setup/SusdsAdapter_base.spec";
import "setup/SusdsAdapter_properties_rate_definitions.spec";

// The pins on this conf's models; an override binds only in the spec a conf verifies.
override function setupSusdsAdapterModels() {
    setupSusdsAdapterRateNeighbours();
}

// The adapter's exact withdrawal at its own friction bound of two raw units, over PSM3 priced at one rate per block.

// --- unit_tests ---

// SA-UT-12: an exact withdrawal from the sUSDS venue consumes at most the USDC it pays plus two raw units.
rule utAySusdsAnExactWithdrawalConsumesAtMostItsUsdcPlusTwoUnits(env e, uint256 usdcOut, address to) {
    setupBaseAYCAdapterValidState(e);

    uint256 consumed = _SusdsAdapter.withdrawExact(e, usdcOut, to);

    assert(to_mathint(consumed) <= usdcOut + 2, "the sUSDS a pull burns is worth at most two units above its USDC");
}

// SA-RC-14: an exact withdrawal from the sUSDS venue can consume more than the USDC it pays.
rule rcAySusdsAnExactWithdrawalCanConsumeMoreThanItsUsdc(env e, uint256 usdcOut, address to) {
    setupBaseAYCAdapterValidState(e);

    uint256 consumed = _SusdsAdapter.withdrawExact(e, usdcOut, to);

    satisfy(to_mathint(consumed) > usdcOut, "a sUSDS pull can burn value above the USDC it pays");
}
