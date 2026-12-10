// ERC-4626 on the vault's own limit for the adapter: no more than its cash and the adapter's shares can pay, no refusal
// within it, and the share preview answering before and after the withdrawal.

function eaVaultHonoursItsLimit(address vault, address usdc) returns bool {
    mathint state = ghostAccVenueState[vault];
    uint256 limit = ghostAccVenueMaxWithdraw(vault, state, _ERC4626Adapter);
    return ghostAccVenueAssets[vault] > 0 && !ghostAccVenueRefusesWithdraw(vault, state)
        && !ghostAccVenueRefusesMaxWithdraw(vault, state)
        && !ghostAccVenueRefusesPreviewRedeem(vault, state) && !ghostAccVenueRefusesPreviewRedeem(vault, state + 1)
        && to_mathint(ghostERC20Balances128[usdc][vault]) >= to_mathint(limit)
        && accVenueSharesForWithdraw(vault, limit) <= to_mathint(ghostERC20Balances128[vault][_ERC4626Adapter]);
}

// The core asks, with no ether, for the reported amount of a vault that honours its limit, the basis within USDC's
// width.
function eaWithdrawalPromised(env e, uint256 cap, address vault, address usdc, address core) returns bool {
    return cap > 0 && e.msg.sender == core && e.msg.value == 0 && ghostAyPrincipal256 <= max_uint128
        && eaVaultHonoursItsLimit(vault, usdc);
}
