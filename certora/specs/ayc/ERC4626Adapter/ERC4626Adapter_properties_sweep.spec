// With no basis and leftover shares that redeem for no USDC, a sweep goes through, and can complete. Own file: its own redeem model.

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

// --- unit_tests ---

// EA-UT-13: a sweep of a venue with no basis goes through when its leftover shares redeem for no USDC.
rule utAyASweepWithNoBasisGoesThroughWhenItsSharesRedeemForNoUsdc(env e, address to) {
    setupBaseAYCAdapterValidState(e);
    requireADustSweepByTheCore(e, to);

    _ERC4626Adapter.sweep@withrevert(e, to);

    assert(!lastReverted, "the core's sweep of share dust that pays nothing is not refused");
}

// --- reachability ---

// EA-RC-09: a sweep of a venue with no basis can go through while its leftover shares redeem for no USDC.
rule rcAyASweepWithNoBasisCanGoThroughWhileItsSharesRedeemForNoUsdc(env e, address to) {
    setupBaseAYCAdapterValidState(e);
    requireADustSweepByTheCore(e, to);
    address vault = _ERC4626Adapter.vault();

    _ERC4626Adapter.sweep(e, to);

    satisfy(ghostERC20Balances128[vault][_ERC4626Adapter] == 0,
        "the sweep of share dust worth no USDC can complete");
}
