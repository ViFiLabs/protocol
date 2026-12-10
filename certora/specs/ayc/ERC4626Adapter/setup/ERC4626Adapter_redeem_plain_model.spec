// The vault's redeem for the plain venue model, which leaves it out: the twin of that model's withdraw, for the scenes
// whose rules reach the sweep door's whole-position redeem.

methods {
    // SAFE: a refusal of the vault, a short share balance, short cash or a pause, is a revert the adapter's call sees
    // SCOPE: share allowances are not modelled; the one caller redeems its own shares (ERC4626Adapter._withdrawAll)
    function _.redeem(uint256 shares, address receiver, address owner) external with (env e)
        => redeemERC4626VenueCVL(calledContract, e.msg.sender, shares, receiver, owner) expect uint256 UNRESOLVED;
}

// A free refusal of a redeem in one vault state; a rule that needs a vault that answers pins it false.
persistent ghost ghostERC4626VenueRefusesRedeem(address, mathint) returns bool;

// redeem: the vault burns exactly `shares` of the owner's shares and pays a free number of assets of its asset to the
// receiver from its own balance; it reverts when the owner holds too few shares or the vault too little cash.
function redeemERC4626VenueCVL(address vault, address caller, uint256 shares, address receiver, address owner)
    returns uint256
{
    address asset = ghostERC4626VenueAsset[vault];
    uint256 assets;
    if (
        ghostERC4626VenueRefusesRedeem(vault, ghostERC4626VenueState[vault])
        || ghostERC20Balances128[vault][owner] < to_mathint(shares)
        || ghostERC20Balances128[asset][vault] < to_mathint(assets)
    ) {
        revert("ERC4626ExceededMaxRedeem, a paused vault or SafeERC20FailedOperation");
    }
    require(burnERC20CVL(vault, owner, shares), "ASSERT: the share burn succeeds");
    require(transferERC20CVL(asset, vault, receiver, assets), "ASSERT: the asset's transfer returns true");
    ghostERC4626VenueState[vault] = ghostERC4626VenueState[vault] + 1;
    return assets;
}
