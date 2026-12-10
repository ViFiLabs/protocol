// The adapter's gross value, _grossValueUSD's line: the vault's floor of its shares times A over S, 0 with no shares.

function grossValueOfTheAdaptersShares() returns mathint {
    address vault = _ERC4626Adapter.vault();
    mathint shares = ghostERC20Balances128[vault][_ERC4626Adapter];
    mathint supply = ghostERC20TotalSupply256[vault];
    return shares == 0 || supply == 0 ? 0 : (shares * ghostAccVenueAssets[vault]) / supply;
}

// A venue with a basis, and a pull of at least its valuation: withdrawExact then zeroes the basis on its own
// branch (usdcOut >= value), never by flooring the cut.
function requireAPullOfAtLeastTheValuation(env e, uint256 usdcOut) {
    require(ghostAyPrincipal256 > 0, "SCOPE: a venue that carries a basis, so the pull is what zeroes it");
    uint256 value = _ERC4626Adapter.valuationInUSDC(e);
    require(usdcOut >= value, "SCOPE: a pull of at least the venue's valuation before it");
}
