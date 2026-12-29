// A full pull of an ERC-4626 venue over its gain ceiling, from one start. Own file: its first rule is expected to fail.

import "setup/ERC4626Adapter_properties_basis_ceiling_point_definitions.spec";

// The pins on this conf's models; an override binds only in the spec a conf verifies.
override function setupERC4626AdapterModels() {
    setupERC4626AdapterAccountingNeighbours();
}

// --- high_level ---

// EA-HL-14c: a full pull of a venue above its gain ceiling leaves shares worth nothing.
// UNSAFE: one venue with a basis of 100,000 USDC, worth 125,000, and one pull; we lose other starts
rule hlAyAPullThatZeroesTheBasisLeavesTheSharesWorthNothingFromOneStart(env e, address to) {
    setupERC4626CeilingPoint(e, to);

    _ERC4626Adapter.withdrawExact(e, AY_CEILING_POINT_PULL(), to);
    mathint grossAfter = grossValueOfTheAdaptersShares();

    assert(ghostAyPrincipal256 == 0 => grossAfter == 0,
        "the shares left once the basis is cut to zero are worth nothing");
}

// --- reachability ---

// EA-RC-06b: a full pull of a venue above its gain ceiling can leave 4,999.999999 USDC behind.
// UNSAFE: one venue with a basis of 100,000 USDC, worth 125,000, and one pull; we lose other starts
rule rcAyAFullPullAboveTheCeilingCanLeaveValueFromOneStart(env e, address to) {
    setupERC4626CeilingPoint(e, to);
    address usdc = _ERC4626Adapter.usdc();
    mathint coreBefore = ghostERC20Balances128[usdc][to];

    uint256 consumed = _ERC4626Adapter.withdrawExact(e, AY_CEILING_POINT_PULL(), to);
    mathint grossAfter = grossValueOfTheAdaptersShares();

    satisfy(ghostAyPrincipal256 == 0 && grossAfter == AY_CEILING_POINT_LEFT()
        && consumed == AY_CEILING_POINT_PULL()
        && ghostERC20Balances128[usdc][to] == coreBefore + AY_CEILING_POINT_PULL(),
        "the core gets its 120,000 USDC, the basis is zero and the venue still holds the value above the ceiling");
}
