// The ERC-4626 vault behind ERC4626Adapter: exact cash on the shared ERC20 ledger, every other answer free.

import "../tokens/erc20.spec";

methods {
    // SAFE: a refusal of the vault, a limit, a pause or a short balance, is a revert the adapter's plain call sees
    function _.deposit(uint256 assets, address receiver) external with (env e)
        => depositERC4626VenueCVL(calledContract, e.msg.sender, assets, receiver) expect uint256 UNRESOLVED;

    // SAFE: a refusal of the vault, illiquid markets, a short balance or a pause, is a revert the adapter's call sees
    // SCOPE: share allowances are not modelled; the one caller withdraws its own shares (ERC4626Adapter._withdraw)
    function _.withdraw(uint256 assets, address receiver, address owner) external with (env e)
        => withdrawERC4626VenueCVL(calledContract, e.msg.sender, assets, receiver, owner) expect uint256 UNRESOLVED;

    // SAFE: the preview may revert, as an ERC-4626 vault may where redeem would; the adapter's plain call sees it
    function _.previewRedeem(uint256 shares) external
        => previewRedeemERC4626VenueCVL(calledContract, shares) expect uint256 UNRESOLVED;

    // SAFE: the limit read may revert; the adapter's plain call sees it
    function _.maxWithdraw(address owner) external
        => maxWithdrawERC4626VenueCVL(calledContract, owner) expect uint256 UNRESOLVED;

    // Called by the adapter's constructor only (ERC4626Adapter constructor)
    function _.asset() external
        => ghostERC4626VenueAsset[calledContract] expect address UNRESOLVED;
}

// The vault's asset: what asset() answers, and the token deposit pulls and withdraw pays. Never written.
persistent ghost mapping(address => address) ghostERC4626VenueAsset;

// The vault's state counter: moves on every deposit and withdrawal and rolls back with a revert, so the free
// answers keyed by it hold between two moves and are fresh after one.
ghost mapping(address => mathint) ghostERC4626VenueState {
    init_state axiom forall address vault. ghostERC4626VenueState[vault] == 0;
}

// Free answers in one vault state.
persistent ghost ghostERC4626VenuePreviewRedeem(address, mathint, uint256) returns uint256;
persistent ghost ghostERC4626VenueMaxWithdraw(address, mathint, address) returns uint256;

// Free refusals in one vault state; a rule that needs a vault that answers pins them false.
persistent ghost ghostERC4626VenueRefusesDeposit(address, mathint) returns bool;
persistent ghost ghostERC4626VenueRefusesWithdraw(address, mathint) returns bool;
persistent ghost ghostERC4626VenueRefusesPreviewRedeem(address, mathint) returns bool;
persistent ghost ghostERC4626VenueRefusesMaxWithdraw(address, mathint) returns bool;

// Call record: the vault's deposits and withdrawals in this rule, and the last of each.
persistent ghost mathint ghostERC4626VenueDepositCalls {
    init_state axiom ghostERC4626VenueDepositCalls == 0;
    axiom ghostERC4626VenueDepositCalls >= 0;
}

persistent ghost mathint ghostERC4626VenueWithdrawCalls {
    init_state axiom ghostERC4626VenueWithdrawCalls == 0;
    axiom ghostERC4626VenueWithdrawCalls >= 0;
}

persistent ghost mathint ghostERC4626VenueLastDeposited256 {
    init_state axiom ghostERC4626VenueLastDeposited256 == 0;
    // SAFE: the axiom restates the uint256 width of the deposit's argument
    axiom ghostERC4626VenueLastDeposited256 >= 0 && ghostERC4626VenueLastDeposited256 <= max_uint256;
}

persistent ghost mathint ghostERC4626VenueLastWithdrawn256 {
    init_state axiom ghostERC4626VenueLastWithdrawn256 == 0;
    // SAFE: the axiom restates the uint256 width of the withdrawal's argument
    axiom ghostERC4626VenueLastWithdrawn256 >= 0 && ghostERC4626VenueLastWithdrawn256 <= max_uint256;
}

persistent ghost address ghostERC4626VenueLastReceiver {
    init_state axiom ghostERC4626VenueLastReceiver == 0;
}

// deposit: the vault pulls exactly `assets` of its asset from its caller under the caller's allowance, as its
// SafeERC20 transferFrom does, and mints a free number of shares to the receiver.
function depositERC4626VenueCVL(address vault, address caller, uint256 assets, address receiver) returns uint256 {
    address asset = ghostERC4626VenueAsset[vault];
    if (
        ghostERC4626VenueRefusesDeposit(vault, ghostERC4626VenueState[vault])
        || ghostERC20Balances128[asset][caller] < to_mathint(assets)
        || (ghostERC20Allowances256[asset][caller][vault] != max_uint256
            && ghostERC20Allowances256[asset][caller][vault] < to_mathint(assets))
    ) {
        revert("ERC4626ExceededMaxDeposit, a paused vault or SafeERC20FailedOperation");
    }
    uint256 shares;
    require(transferFromERC20CVL(asset, vault, caller, vault, assets), "ASSERT: the asset's transferFrom returns true");
    require(mintERC20CVL(vault, receiver, shares), "ASSERT: the share mint succeeds");
    ghostERC4626VenueState[vault] = ghostERC4626VenueState[vault] + 1;
    ghostERC4626VenueDepositCalls = ghostERC4626VenueDepositCalls + 1;
    ghostERC4626VenueLastDeposited256 = assets;
    return shares;
}

// withdraw: the vault burns a free number of the owner's shares and pays exactly `assets` of its asset to the
// receiver from its own balance; it reverts when the owner holds too few shares or the vault too little cash.
function withdrawERC4626VenueCVL(address vault, address caller, uint256 assets, address receiver, address owner)
    returns uint256
{
    address asset = ghostERC4626VenueAsset[vault];
    uint256 shares;
    if (
        ghostERC4626VenueRefusesWithdraw(vault, ghostERC4626VenueState[vault])
        || ghostERC20Balances128[vault][owner] < to_mathint(shares)
        || ghostERC20Balances128[asset][vault] < to_mathint(assets)
    ) {
        revert("ERC4626ExceededMaxWithdraw, a paused vault or SafeERC20FailedOperation");
    }
    require(burnERC20CVL(vault, owner, shares), "ASSERT: the share burn succeeds");
    require(transferERC20CVL(asset, vault, receiver, assets), "ASSERT: the asset's transfer returns true");
    ghostERC4626VenueState[vault] = ghostERC4626VenueState[vault] + 1;
    ghostERC4626VenueWithdrawCalls = ghostERC4626VenueWithdrawCalls + 1;
    ghostERC4626VenueLastWithdrawn256 = assets;
    ghostERC4626VenueLastReceiver = receiver;
    return shares;
}

function previewRedeemERC4626VenueCVL(address vault, uint256 shares) returns uint256 {
    if (ghostERC4626VenueRefusesPreviewRedeem(vault, ghostERC4626VenueState[vault])) {
        revert("the vault refuses the preview");
    }
    return ghostERC4626VenuePreviewRedeem(vault, ghostERC4626VenueState[vault], shares);
}

function maxWithdrawERC4626VenueCVL(address vault, address owner) returns uint256 {
    if (ghostERC4626VenueRefusesMaxWithdraw(vault, ghostERC4626VenueState[vault])) {
        revert("the vault refuses the limit read");
    }
    return ghostERC4626VenueMaxWithdraw(vault, ghostERC4626VenueState[vault], owner);
}

function setupERC4626Venue(address vault, address adapter, address asset) {
    require(vault != 0 && vault != adapter && vault != asset,
        "SCOPE: the vault is a deployed contract of its own, neither the adapter nor its asset");
}
