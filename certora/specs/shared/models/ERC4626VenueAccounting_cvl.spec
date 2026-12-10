// An ERC-4626 vault that keeps its own share accounting: total assets over total shares, the price free, the
// rounding of ERC-4626 (deposit and preview down, withdraw up); the shared ledger holds its cash and its shares.

import "../tokens/erc20.spec";

methods {
    // SAFE: a refusal of the vault, a limit, a pause or a short balance, is a revert the adapter's plain call sees
    function _.deposit(uint256 assets, address receiver) external with (env e)
        => depositAccVenueCVL(calledContract, e.msg.sender, assets, receiver) expect uint256 UNRESOLVED;

    // SAFE: a refusal of the vault, illiquid markets, a short balance or a pause, is a revert the adapter's call sees
    // SCOPE: share allowances are not modelled; the one caller withdraws its own shares (ERC4626Adapter._withdraw)
    function _.withdraw(uint256 assets, address receiver, address owner) external with (env e)
        => withdrawAccVenueCVL(calledContract, e.msg.sender, assets, receiver, owner) expect uint256 UNRESOLVED;

    // SAFE: the preview may revert, as an ERC-4626 vault may where redeem would; the adapter's plain call sees it
    function _.previewRedeem(uint256 shares) external
        => previewRedeemAccVenueCVL(calledContract, shares) expect uint256 UNRESOLVED;

    // SAFE: the limit read may revert; the adapter's plain call sees it
    function _.maxWithdraw(address owner) external
        => maxWithdrawAccVenueCVL(calledContract, owner) expect uint256 UNRESOLVED;

    // Called by the adapter's constructor only (ERC4626Adapter constructor)
    function _.asset() external
        => ghostERC4626VenueAsset[calledContract] expect address UNRESOLVED;
}

// The vault's asset under the shared model's name, so the scene's valid state reads it: never written.
persistent ghost mapping(address => address) ghostERC4626VenueAsset;

// The vault's total assets: its cash and what it holds elsewhere, at least the cash (setupAccVenue); a deposit and
// a withdrawal move it by their assets and roll back with a revert. Its shares are the share token's own supply.
ghost mapping(address => mathint) ghostAccVenueAssets;

// The vault's state counter, for the free answers that are not its accounting (a limit read, a refusal).
ghost mapping(address => mathint) ghostAccVenueState {
    init_state axiom forall address vault. ghostAccVenueState[vault] == 0;
}

persistent ghost ghostAccVenueMaxWithdraw(address, mathint, address) returns uint256;
persistent ghost ghostAccVenueRefusesDeposit(address, mathint) returns bool;
persistent ghost ghostAccVenueRefusesWithdraw(address, mathint) returns bool;
persistent ghost ghostAccVenueRefusesPreviewRedeem(address, mathint) returns bool;
persistent ghost ghostAccVenueRefusesMaxWithdraw(address, mathint) returns bool;

// The shares a deposit of `assets` mints: floor(assets * S / A); into a vault with no shares one for one, the
// pre-offset form (OpenZeppelin's virtual offset is a free A and S); a vault with shares and no assets refuses.
function accVenueSharesForDeposit(address vault, uint256 assets) returns mathint {
    mathint s = ghostERC20TotalSupply256[vault];
    mathint a = ghostAccVenueAssets[vault];
    return s == 0 ? to_mathint(assets) : (assets * s) / a;
}

// The shares a withdrawal of `assets` burns: ceil(assets * S / A); from a vault with no shares one for one, the
// pre-offset form the deposit mints by, so an owner who holds none is refused.
function accVenueSharesForWithdraw(address vault, uint256 assets) returns mathint {
    mathint s = ghostERC20TotalSupply256[vault];
    mathint a = ghostAccVenueAssets[vault];
    return s == 0 ? to_mathint(assets) : (assets * s + a - 1) / a;
}

// deposit: the vault pulls exactly `assets` from its caller under the caller's allowance and mints the rounded-down
// shares to the receiver; its total assets rise by `assets`.
function depositAccVenueCVL(address vault, address caller, uint256 assets, address receiver) returns uint256 {
    address asset = ghostERC4626VenueAsset[vault];
    if (ghostERC20TotalSupply256[vault] > 0 && ghostAccVenueAssets[vault] == 0) {
        revert("ERC4626ExceededMaxDeposit: the vault has shares and no assets");
    }
    mathint minted = accVenueSharesForDeposit(vault, assets);
    if (
        ghostAccVenueRefusesDeposit(vault, ghostAccVenueState[vault])
        || ghostERC20Balances128[asset][caller] < to_mathint(assets)
        || (ghostERC20Allowances256[asset][caller][vault] != max_uint256
            && ghostERC20Allowances256[asset][caller][vault] < to_mathint(assets))
        || minted > max_uint256
    ) {
        revert("ERC4626ExceededMaxDeposit, a paused vault or SafeERC20FailedOperation");
    }
    uint256 shares = require_uint256(minted);
    require(transferFromERC20CVL(asset, vault, caller, vault, assets), "ASSERT: the asset's transferFrom returns true");
    require(mintERC20CVL(vault, receiver, shares), "ASSERT: the share mint succeeds");
    ghostAccVenueAssets[vault] = ghostAccVenueAssets[vault] + assets;
    ghostAccVenueState[vault] = ghostAccVenueState[vault] + 1;
    return shares;
}

// withdraw: the vault burns the rounded-up shares of the owner and pays exactly `assets` from its cash; it refuses
// when it holds no assets (the round-up divides by A), the owner too few shares, or the vault too little cash.
function withdrawAccVenueCVL(address vault, address caller, uint256 assets, address receiver, address owner)
    returns uint256
{
    address asset = ghostERC4626VenueAsset[vault];
    if (ghostAccVenueAssets[vault] == 0) {
        revert("ERC4626ExceededMaxWithdraw: the vault holds nothing");
    }
    mathint burnt = accVenueSharesForWithdraw(vault, assets);
    if (
        ghostAccVenueRefusesWithdraw(vault, ghostAccVenueState[vault])
        || ghostERC20Balances128[vault][owner] < burnt
        || ghostERC20Balances128[asset][vault] < to_mathint(assets)
    ) {
        revert("ERC4626ExceededMaxWithdraw, a paused vault or SafeERC20FailedOperation");
    }
    uint256 shares = require_uint256(burnt);
    require(burnERC20CVL(vault, owner, shares), "ASSERT: the share burn succeeds");
    require(transferERC20CVL(asset, vault, receiver, assets), "ASSERT: the asset's transfer returns true");
    ghostAccVenueAssets[vault] = ghostAccVenueAssets[vault] - assets;
    ghostAccVenueState[vault] = ghostAccVenueState[vault] + 1;
    return shares;
}

// previewRedeem: floor(shares * A / S), and 0 from a vault with no shares.
function previewRedeemAccVenueCVL(address vault, uint256 shares) returns uint256 {
    if (ghostAccVenueRefusesPreviewRedeem(vault, ghostAccVenueState[vault])) {
        revert("the vault refuses the preview");
    }
    mathint s = ghostERC20TotalSupply256[vault];
    return s == 0 ? 0 : require_uint256((shares * ghostAccVenueAssets[vault]) / s);
}

function maxWithdrawAccVenueCVL(address vault, address owner) returns uint256 {
    if (ghostAccVenueRefusesMaxWithdraw(vault, ghostAccVenueState[vault])) {
        revert("the vault refuses the limit read");
    }
    return ghostAccVenueMaxWithdraw(vault, ghostAccVenueState[vault], owner);
}

function setupAccVenue(address vault, address adapter, address asset) {
    require(vault != 0 && vault != adapter && vault != asset,
        "SCOPE: the vault is a deployed contract of its own, neither the adapter nor its asset");
    require(ghostAccVenueAssets[vault] >= to_mathint(ghostERC20Balances128[asset][vault]),
        "TRUSTED: an ERC-4626 vault counts its own cash among its total assets; the rest it holds elsewhere is free");
    require(ghostAccVenueAssets[vault] <= max_uint128 && ghostERC20TotalSupply256[vault] <= max_uint128,
        "UNSAFE: the vault's assets and shares fit 128 bits");
}
