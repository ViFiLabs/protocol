// A pull of at least the value that zeroes the basis leaves the shares worthless, or can leave them value. Own file: its own definitions.

import "ERC4626Adapter_valid_state.spec";
import "setup/ERC4626Adapter_solo_accounting.spec";
import "setup/ERC4626Adapter_properties_basis_definitions.spec";

// The pins on this conf's models; an override binds only in the spec a conf verifies.
override function setupERC4626AdapterModels() {
    setupERC4626AdapterAccountingNeighbours();
}

// The adapter over a vault that keeps its own share accounting, so the shares a pull leaves keep the vault's price.

// --- unit_tests ---

// EA-UT-11: a pull of at least an AYC venue's valuation that zeroes its basis leaves its shares worth nothing.
rule utAyAPullThatZeroesTheBasisLeavesTheSharesWorthNothing(env e, uint256 usdcOut, address to) {
    setupBaseAYCAdapterValidState(e);
    requireAPullOfAtLeastTheValuation(e, usdcOut);

    _ERC4626Adapter.withdrawExact(e, usdcOut, to);
    mathint grossAfter = grossValueOfTheAdaptersShares();

    assert(ghostAyPrincipal256 == 0 => grossAfter == 0,
        "the shares left once the basis is cut to zero are worth nothing");
}

// --- reachability ---

// EA-RC-06: a pull of at least an AYC venue's valuation can zero its basis while its shares keep value.
rule rcAyAPullThatZeroesTheBasisCanLeaveTheSharesValue(env e, uint256 usdcOut, address to) {
    setupBaseAYCAdapterValidState(e);
    requireAPullOfAtLeastTheValuation(e, usdcOut);

    _ERC4626Adapter.withdrawExact(e, usdcOut, to);
    mathint grossAfter = grossValueOfTheAdaptersShares();

    satisfy(ghostAyPrincipal256 == 0 && grossAfter > 0,
        "the basis can reach zero while the shares left still hold value");
}
