// A deposit can raise its shares' value by less than its USDC less one raw unit. Own file: by topic only.

import "ERC4626Adapter_valid_state.spec";
import "setup/ERC4626Adapter_solo_accounting.spec";
import "setup/ERC4626Adapter_properties_deposit_definitions.spec";

// The pins on this conf's models; an override binds only in the spec a conf verifies.
override function setupERC4626AdapterModels() {
    setupERC4626AdapterAccountingNeighbours();
}

// The adapter over a vault that keeps its own share accounting, so a deposit buys shares at the vault's own floor.

// --- reachability ---

// EA-RC-07: a deposit can leave the shares' gain more than one raw unit below its USDC.
rule rcAyADepositCanAddLessValueToTheSharesThanItsUsdcLessOneUnit(env e, uint256 usdcIn) {
    setupBaseAYCAdapterValidState(e);
    mathint grossBefore = grossValueOfTheAdaptersShares();

    _ERC4626Adapter.deposit(e, usdcIn);
    mathint grossAfter = grossValueOfTheAdaptersShares();

    satisfy(grossAfter < grossBefore + usdcIn - 1,
        "other holders can take more than a raw unit of the deposit's value");
}
