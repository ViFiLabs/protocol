// The helper functions of the ERC4626Adapter properties spec, which imports this file.

// The account that holds the venue's USDC, for the family's rule body: the vault itself.
function ayVenueUsdcHolder() returns address {
    return _ERC4626Adapter.vault();
}
