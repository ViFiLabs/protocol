// The core can withdraw the vault's reported limit through the adapter. Own file: its own definitions.

import "ERC4626Adapter_valid_state.spec";
import "setup/ERC4626Adapter_solo_accounting.spec";
import "setup/ERC4626Adapter_properties_capacity_definitions.spec";

// The pins on this conf's models; an override binds only in the spec a conf verifies.
override function setupERC4626AdapterModels() {
    setupERC4626AdapterAccountingNeighbours();
}

// The core's withdrawal of the amount the adapter reports withdrawable now, over a vault that keeps its own share
// accounting and honours its reported limit as ERC-4626 states it.

// --- reachability ---

// EA-RC-08: the core can withdraw the vault's reported limit through the adapter.
rule rcAyTheCoreCanWithdrawTheVaultsReportedLimit(env e) {
    setupBaseAYCAdapterValidState(e);

    address vault = _ERC4626Adapter.vault();
    address usdc = _ERC4626Adapter.usdc();
    address core = _ERC4626Adapter.metaVifi();
    uint256 cap = _ERC4626Adapter.withdrawableNow(e);
    bool promised = eaWithdrawalPromised(e, cap, vault, usdc, core);

    _ERC4626Adapter.withdrawExact(e, cap, core);

    satisfy(promised, "a withdrawal at the reported limit completes");
}
