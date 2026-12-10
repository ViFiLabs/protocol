// From a supported vault, an exact withdrawal can consume two raw units above the USDC it pays. Own file: its own definitions.

import "ERC4626Adapter_valid_state.spec";
import "setup/ERC4626Adapter_solo_accounting.spec";
import "setup/ERC4626Adapter_properties_supported_vault_definitions.spec";

// The pins on this conf's models; an override binds only in the spec a conf verifies.
override function setupERC4626AdapterModels() {
    setupERC4626AdapterAccountingNeighbours();
}

// The tightness of the adapter's exact withdrawal at its own friction bound of two raw units, over a vault the client
// supports, a share unit worth at most one raw USDC, that keeps its own share accounting.

// --- reachability ---

// EA-RC-05a: an exact withdrawal from a supported AYC venue can consume two raw units above the USDC it pays.
rule rcAyAnExactWithdrawalFromASupportedVaultCanConsumeTwoUnitsAboveItsUsdc(env e, uint256 usdcOut, address to) {
    setupBaseAYCAdapterValidState(e);
    require(eaVaultIsSupported(_ERC4626Adapter.vault()),
        "SCOPE: the witness is a vault whose share unit is worth at most one raw USDC");

    uint256 consumed = _ERC4626Adapter.withdrawExact(e, usdcOut, to);

    satisfy(to_mathint(consumed) == usdcOut + 2,
        "a supported vault's pull can burn shares worth two units over its USDC");
}
