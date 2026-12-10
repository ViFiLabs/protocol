// The vault's redeem, which the accounting model leaves out, for the sweep's conf alone. It pays the floor of
// shares * A / S from that model's ghosts; its one free refusal is a redeem that pays no assets (Solmate's ERC4626).

methods {
    // SCOPE: the one free refusal is a redeem that pays no assets; a short share balance or short cash reverts
    // SCOPE: share allowances are not modelled; the one caller redeems its own shares (ERC4626Adapter._withdrawAll)
    function _.redeem(uint256 shares, address receiver, address owner) external with (env e)
        => redeemAccVenueCVL(calledContract, e.msg.sender, shares, receiver, owner) expect uint256 UNRESOLVED;
}

// Whether the vault refuses a redeem that pays no assets, free per vault and state: the class that refuses it.
persistent ghost ghostAccVenueRefusesEmptyRedeem(address, mathint) returns bool;

// redeem: the owner's shares burnt and floor(shares * A / S) paid from the vault's cash, 0 from a vault with no
// shares; its total assets fall by what it pays.
function redeemAccVenueCVL(address vault, address caller, uint256 shares, address receiver, address owner)
    returns uint256
{
    address asset = ghostERC4626VenueAsset[vault];
    mathint supply = ghostERC20TotalSupply256[vault];
    mathint paid = supply == 0 ? 0 : (shares * ghostAccVenueAssets[vault]) / supply;
    if (paid == 0 && ghostAccVenueRefusesEmptyRedeem(vault, ghostAccVenueState[vault])) {
        revert("the vault refuses a redeem that pays no assets");
    }
    if (ghostERC20Balances128[vault][owner] < to_mathint(shares) || ghostERC20Balances128[asset][vault] < paid) {
        revert("ERC4626ExceededMaxRedeem or SafeERC20FailedOperation");
    }
    uint256 assets = require_uint256(paid);
    require(burnERC20CVL(vault, owner, shares), "ASSERT: the share burn succeeds");
    require(transferERC20CVL(asset, vault, receiver, assets), "ASSERT: the asset's transfer returns true");
    ghostAccVenueAssets[vault] = ghostAccVenueAssets[vault] - assets;
    ghostAccVenueState[vault] = ghostAccVenueState[vault] + 1;
    return assets;
}
