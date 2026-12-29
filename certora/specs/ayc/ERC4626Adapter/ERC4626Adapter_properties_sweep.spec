// A sweep with no basis and shares valued at no USDC goes through, and can leave them. Own file: its own redeem model.

import "ERC4626Adapter_valid_state.spec";
import "setup/ERC4626Adapter_solo_accounting.spec";
import "setup/ERC4626Adapter_properties_basis_definitions.spec";
import "setup/ERC4626Adapter_redeem_model.spec";
import "setup/ERC4626Adapter_properties_sweep_definitions.spec";

// The pins on this conf's models; an override binds only in the spec a conf verifies.
override function setupERC4626AdapterModels() {
    setupERC4626AdapterAccountingNeighbours();
}

// The adapter's sweep over a vault that keeps its own share accounting and may refuse a redeem that pays nothing.

// --- high_level ---

// EA-HL-16a: a sweep with no basis goes through when the vault values the shares at zero.
rule hlAyASweepWithNoBasisGoesThroughWhenItsVaultValuesTheSharesAtNoUsdc(env e, address to) {
    setupBaseAYCAdapterValidState(e);
    requireADustSweepByTheCore(e, to);
    address vault = _ERC4626Adapter.vault();
    require(!ghostAccVenueRefusesPreviewRedeem(vault, ghostAccVenueState[vault]),
        "UNSAFE: drops a vault that refuses to value the shares (previewRedeem), where the sweep reverts");

    _ERC4626Adapter.sweep@withrevert(e, to);
    bool reverted = lastReverted;

    assert(!reverted, "the core's sweep of shares the vault values at no USDC is not refused");
}

// --- reachability ---

// EA-RC-09a: a sweep with no basis can leave shares worth no USDC in the adapter.
rule rcAyASweepWithNoBasisCanLeaveSharesWorthNoUsdcInTheAdapter(env e, address to) {
    setupBaseAYCAdapterValidState(e);
    requireADustSweepByTheCore(e, to);
    address vault = _ERC4626Adapter.vault();

    mathint sharesBefore = ghostERC20Balances128[vault][_ERC4626Adapter];

    _ERC4626Adapter.sweep(e, to);

    mathint sharesAfter = ghostERC20Balances128[vault][_ERC4626Adapter];

    satisfy(sharesAfter == sharesBefore && sharesAfter > 0,
        "the sweep completes and the shares worth no USDC stay in the adapter");
}
