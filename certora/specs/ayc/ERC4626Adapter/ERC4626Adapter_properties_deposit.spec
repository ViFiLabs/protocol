// A deposit raises its shares' value by at least its USDC less one raw unit, or can add less. Own file: by topic only.

import "ERC4626Adapter_valid_state.spec";
import "setup/ERC4626Adapter_solo_accounting.spec";
import "setup/ERC4626Adapter_properties_deposit_definitions.spec";

// The pins on this conf's models; an override binds only in the spec a conf verifies.
override function setupERC4626AdapterModels() {
    setupERC4626AdapterAccountingNeighbours();
}

// The adapter over a vault that keeps its own share accounting, so a deposit buys shares at the vault's own floor.

// --- unit_tests ---

// EA-UT-12: a deposit into an AYC venue raises the value of its shares by at least its USDC less one raw unit.
rule utAyADepositRaisesTheSharesValueByItsUsdcLessOneUnit(env e, uint256 usdcIn) {
    setupBaseAYCAdapterValidState(e);
    mathint grossBefore = grossValueOfTheAdaptersShares();

    _ERC4626Adapter.deposit(e, usdcIn);
    mathint grossAfter = grossValueOfTheAdaptersShares();

    assert(grossAfter >= grossBefore + usdcIn - 1,
        "the adapter's shares gain all the USDC it puts in, bar one raw unit");
}

// --- reachability ---

// EA-RC-07: a deposit into an AYC venue can add less value to its shares than its USDC less one raw unit.
rule rcAyADepositCanAddLessValueToTheSharesThanItsUsdcLessOneUnit(env e, uint256 usdcIn) {
    setupBaseAYCAdapterValidState(e);
    mathint grossBefore = grossValueOfTheAdaptersShares();

    _ERC4626Adapter.deposit(e, usdcIn);
    mathint grossAfter = grossValueOfTheAdaptersShares();

    satisfy(grossAfter < grossBefore + usdcIn - 1,
        "other holders can take more than a raw unit of the deposit's value");
}
