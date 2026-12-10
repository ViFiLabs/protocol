// The setup of the supported-vault properties: the client's support condition for an ERC-4626 venue, and the vault's
// refusals of a deposit, over a vault that keeps its own share accounting.

// A vault the client supports (IBaseAYCAdapter.deposit): a share unit worth at most one raw USDC, its total assets at
// most its shares.
function eaVaultIsSupported(address vault) returns bool {
    return ghostAccVenueAssets[vault] <= to_mathint(ghostERC20TotalSupply256[vault]);
}

// The vault's refusals of the adapter's deposit of usdcIn: the deposit itself, shares with no assets behind them, or a
// value read of the adapter's shares, before the deposit at the vault's state or after it at the next.
function eaVaultRefusesADeposit(address vault, uint256 usdcIn) returns bool {
    mathint state = ghostAccVenueState[vault];
    mathint supply = ghostERC20TotalSupply256[vault];
    mathint assets = ghostAccVenueAssets[vault];
    mathint held = ghostERC20Balances128[vault][_ERC4626Adapter];
    mathint minted = supply == 0 ? to_mathint(usdcIn) : (assets == 0 ? 0 : (usdcIn * supply) / assets);
    return ghostAccVenueRefusesDeposit(vault, state) || (supply > 0 && assets == 0)
        || (held > 0 && ghostAccVenueRefusesPreviewRedeem(vault, state))
        || (held + minted > 0 && ghostAccVenueRefusesPreviewRedeem(vault, state + 1));
}
