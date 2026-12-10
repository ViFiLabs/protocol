// What fails a deposit into a supported vault; the core can withdraw its reported limit. Own file: its own definitions.

import "ERC4626Adapter_valid_state.spec";
import "setup/ERC4626Adapter_solo_accounting.spec";
import "setup/ERC4626Adapter_properties_capacity_definitions.spec";
import "setup/ERC4626Adapter_properties_supported_vault_definitions.spec";

// The pins on this conf's models; an override binds only in the spec a conf verifies.
override function setupERC4626AdapterModels() {
    setupERC4626AdapterAccountingNeighbours();
}

// The adapter's deposit and its withdrawal of the vault's reported limit, over a vault the client supports, a share
// unit worth at most one raw USDC, that keeps its own share accounting.

// --- reverts ---

// AY-RV-02a: only a stranger, an overflow or a refusing vault fails a funded deposit into a supported vault.
rule rvAyDepositIntoASupportedVaultFailsOnlyForAStrangerAnOverflowOrARefusingVault(env e, uint256 usdcIn) {
    setupBaseAYCAdapterValidState(e);

    address usdc = _ERC4626Adapter.usdc();
    mathint payerAllowance = ghostERC20Allowances256[usdc][e.msg.sender][_ERC4626Adapter];
    require(ghostERC20Balances128[usdc][e.msg.sender] >= to_mathint(usdcIn)
        && (payerAllowance == max_uint256 || payerAllowance >= to_mathint(usdcIn)),
        "SCOPE: a caller holding and approving the amount, as the core does before it deposits");

    address vault = _ERC4626Adapter.vault();
    require(eaVaultIsSupported(vault),
        "UNSAFE: drops vaults whose share unit is worth more than one raw USDC, which the client does not support");
    bool callerNotCore = e.msg.sender != _ERC4626Adapter.metaVifi();
    bool basisOverflows = ghostAyPrincipal256 + usdcIn > max_uint256;
    bool vaultRefuses = eaVaultRefusesADeposit(vault, usdcIn);

    _ERC4626Adapter.deposit@withrevert(e, usdcIn);
    bool reverted = lastReverted;

    assert(reverted => (callerNotCore || basisOverflows || vaultRefuses),
        "a funded deposit into a supported vault fails only for a stranger, an overflow or a refusing vault");
}

// --- reachability ---

// EA-RC-08a: the core can withdraw a supported vault's reported limit through the adapter.
rule rcAyTheCoreCanWithdrawASupportedVaultsReportedLimit(env e) {
    setupBaseAYCAdapterValidState(e);

    address vault = _ERC4626Adapter.vault();
    address usdc = _ERC4626Adapter.usdc();
    address core = _ERC4626Adapter.metaVifi();
    require(eaVaultIsSupported(vault),
        "SCOPE: the witness is a vault whose share unit is worth at most one raw USDC, as the client supports");
    uint256 cap = _ERC4626Adapter.withdrawableNow(e);
    bool promised = eaWithdrawalPromised(e, cap, vault, usdc, core);

    _ERC4626Adapter.withdrawExact(e, cap, core);

    satisfy(promised, "a withdrawal at a supported vault's reported limit completes");
}
