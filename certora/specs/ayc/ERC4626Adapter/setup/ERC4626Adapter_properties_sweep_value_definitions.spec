// The setup of the sweep's value over a vault that keeps its own share accounting: the core's sweep of a venue with
// no basis whose shares are worth something, and the vault's cash that lets it pay them.

// A venue with no basis, swept by the core, as the delisting's gate and its call require.
function requireASweepWithNoBasisByTheCore(env e) {
    require(ghostAyPrincipal256 == 0, "SCOPE: a venue with no basis, as the core's delisting gate requires");
    require(e.msg.sender == _ERC4626Adapter.metaVifi(), "SCOPE: the core sweeps the venue, as its delisting does");
}

// The vault holds in cash what the adapter's shares are worth, so it can pay their redeem.
function eaSweepVaultPays(mathint worth) returns bool {
    address vault = _ERC4626Adapter.vault();
    return to_mathint(ghostERC20Balances128[_ERC4626Adapter.usdc()][vault]) >= worth;
}
