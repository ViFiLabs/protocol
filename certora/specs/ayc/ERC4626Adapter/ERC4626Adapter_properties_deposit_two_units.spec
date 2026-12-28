// A deposit raises its shares' value by at least its USDC less two raw units, and can fall two units short. Own file: by topic only.

import "ERC4626Adapter_valid_state.spec";
import "setup/ERC4626Adapter_solo_accounting.spec";
import "setup/ERC4626Adapter_properties_deposit_definitions.spec";

// The pins on this conf's models; an override binds only in the spec a conf verifies.
override function setupERC4626AdapterModels() {
    setupERC4626AdapterAccountingNeighbours();
}

// The adapter's deposit at its own friction bound of two raw units, over a vault that keeps its own share accounting.

// --- high_level ---

// EA-HL-15a: a deposit raises the shares' value by at least its USDC less two raw units.
rule hlAyADepositRaisesTheSharesValueByItsUsdcLessTwoUnits(env e, uint256 usdcIn) {
    setupBaseAYCAdapterValidState(e);
    mathint grossBefore = grossValueOfTheAdaptersShares();

    _ERC4626Adapter.deposit(e, usdcIn);
    mathint grossAfter = grossValueOfTheAdaptersShares();

    assert(grossAfter >= grossBefore + usdcIn - 2,
        "the value the deposit buys falls at most two raw units short of its USDC");
}

// --- reachability ---

// EA-RC-07a: a deposit can leave the shares' gain exactly two raw units below its USDC.
rule rcAyADepositCanGoThroughWithTheSharesValueTwoUnitsShort(env e, uint256 usdcIn) {
    setupBaseAYCAdapterValidState(e);
    mathint grossBefore = grossValueOfTheAdaptersShares();

    _ERC4626Adapter.deposit(e, usdcIn);
    mathint grossAfter = grossValueOfTheAdaptersShares();

    satisfy(grossAfter == grossBefore + usdcIn - 2,
        "the deposit lands exactly at the fixed bound of two raw units");
}
