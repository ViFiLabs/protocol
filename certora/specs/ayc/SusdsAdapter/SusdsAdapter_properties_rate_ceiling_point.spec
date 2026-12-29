// A full pull of an sUSDS venue above its gain ceiling, from one start. Own file: its first rule is expected to fail.

import "setup/SusdsAdapter_base.spec";
import "setup/SusdsAdapter_properties_rate_ceiling_point_definitions.spec";

// The pins on this conf's models; an override binds only in the spec a conf verifies.
override function setupSusdsAdapterModels() {
    setupSusdsAdapterRateNeighbours();
}

// --- high_level ---

// SA-HL-13c: a full pull of a venue above its gain ceiling leaves no sUSDS of value.
// UNSAFE: one venue with a basis of 100,000 USDC, worth 125,000, and one pull; we lose other starts
rule hlAySusdsAPullThatZeroesTheBasisLeavesNoSusdsOfValueFromOneStart(env e, address to) {
    setupSusdsCeilingPoint(e, to);

    _SusdsAdapter.withdrawExact(e, AY_SUSDS_CEILING_POINT_PULL(), to);
    mathint grossAfter = grossValueOfTheAdaptersSusds(e);

    assert(ghostAyPrincipal256 == 0 => grossAfter == 0,
        "the sUSDS left once the basis is cut to zero is worth nothing at PSM3's rate");
}

// --- reachability ---

// SA-RC-07c: a full pull of a venue above its gain ceiling can leave 4,999.999998 USDC behind.
// UNSAFE: one venue with a basis of 100,000 USDC, worth 125,000, and one pull; we lose other starts
rule rcAySusdsAFullPullAboveTheCeilingCanLeaveValueFromOneStart(env e, address to) {
    setupSusdsCeilingPoint(e, to);
    address usdc = _SusdsAdapter.usdc();
    mathint coreBefore = ghostERC20Balances128[usdc][to];

    uint256 consumed = _SusdsAdapter.withdrawExact(e, AY_SUSDS_CEILING_POINT_PULL(), to);
    mathint grossAfter = grossValueOfTheAdaptersSusds(e);

    satisfy(ghostAyPrincipal256 == 0 && grossAfter == AY_SUSDS_CEILING_POINT_LEFT()
        && consumed == AY_SUSDS_CEILING_POINT_PULL()
        && ghostERC20Balances128[usdc][to] == coreBefore + AY_SUSDS_CEILING_POINT_PULL(),
        "the core gets its 120,000 USDC, the basis is zero and the venue still holds the value above the ceiling");
}
