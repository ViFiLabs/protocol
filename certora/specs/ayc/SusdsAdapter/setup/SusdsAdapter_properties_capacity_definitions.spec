// PSM3's terms for an exact-out sale of sUSDS for the amount in USDC, at most par and within the position, paid
// from a pocket that lets PSM3 move its USDC; the core asks with no ether, the basis within USDC's width.

function saWithdrawalPromised(env e, uint256 amount, address usdc, address core) returns bool {
    mathint quote = ghostPSM3QuoteExactOut[SUSDS_AY_CVL()][usdc][amount][e.block.timestamp];
    return amount > 0 && e.msg.sender == core && e.msg.value == 0 && ghostAyPrincipal256 <= max_uint128
        && quote <= amount * 10 ^ 12
        && quote <= to_mathint(ghostERC20Balances128[SUSDS_AY_CVL()][_SusdsAdapter])
        && (ghostPSM3Pocket == PSM3_AY_CVL()
            || to_mathint(ghostERC20Allowances256[usdc][ghostPSM3Pocket][PSM3_AY_CVL()]) >= to_mathint(amount));
}

// The pocket's USDC the adapter reports, capped at the position's value.
function saPocketPayUpToTheValue(env e) returns uint256 {
    uint256 pocketPays = _SusdsAdapter.withdrawableNow(e);
    uint256 value = _SusdsAdapter.valuationInUSDC(e);
    return pocketPays < value ? pocketPays : value;
}
