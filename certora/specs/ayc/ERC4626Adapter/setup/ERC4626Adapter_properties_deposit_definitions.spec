// The adapter's gross value, _grossValueUSD's line: the vault's floor of its shares times A over S, 0 with no shares.
function grossValueOfTheAdaptersShares() returns mathint {
    address vault = _ERC4626Adapter.vault();
    mathint shares = ghostERC20Balances128[vault][_ERC4626Adapter];
    mathint supply = ghostERC20TotalSupply256[vault];
    return shares == 0 || supply == 0 ? 0 : (shares * ghostAccVenueAssets[vault]) / supply;
}
