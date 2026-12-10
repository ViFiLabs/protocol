// A venue with no basis whose leftover shares the vault values at no USDC, swept by the core to itself, as its
// delisting sweeps a venue the gate lets through.
function requireADustSweepByTheCore(env e, address to) {
    address vault = _ERC4626Adapter.vault();
    require(ghostAyPrincipal256 == 0, "SCOPE: a venue with no basis, as the core's delisting gate requires");
    require(ghostERC20Balances128[vault][_ERC4626Adapter] > 0,
        "SCOPE: the adapter still holds shares of its vault");
    require(grossValueOfTheAdaptersShares() == 0, "SCOPE: the vault values those shares at no USDC");
    require(e.msg.sender == _ERC4626Adapter.metaVifi(), "SCOPE: the core sweeps the venue, as its delisting does");
    require(to == _ERC4626Adapter.metaVifi(), "SCOPE: the sweep pays the core itself, as its delisting asks");
}
