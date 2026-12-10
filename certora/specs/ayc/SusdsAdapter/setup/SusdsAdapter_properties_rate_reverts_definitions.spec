// The setup of the sUSDS reverts at one PSM3 rate: what a deposit buys and an exact-out sale costs at the block's
// rate, and the terms of the core's pull of the pocket's pay up to the position's value.

// The sUSDS usdcIn buys at the block's rate, PSM3's quote rounded down (PSM3._convertToSUsds, then 12 decimals).
function saSusdsBoughtAtTheBlocksRate(env e, uint256 usdcIn) returns mathint {
    return (usdcIn * PSM3_RATE_RAY() / ghostPSM3RateAt[e.block.timestamp]) * USDC_TO_SUSDS_AY_CVL();
}

// The sUSDS an exact-out sale for amount USDC costs at the block's rate, PSM3's quote rounded up.
function saSusdsSoldAtTheBlocksRate(env e, uint256 amount) returns mathint {
    mathint rate = ghostPSM3RateAt[e.block.timestamp];
    return ((amount * PSM3_RATE_RAY() + rate - 1) / rate) * USDC_TO_SUSDS_AY_CVL();
}

// PSM3's terms at one rate for an exact-out sale of sUSDS for the amount, within the position, from a pocket that
// lets PSM3 move its USDC; no ether, the basis within USDC's width; a rate at or above par costs at most par.
function saRateWithdrawalPromised(env e, uint256 amount, address usdc, address core) returns bool {
    return amount > 0 && e.msg.sender == core && e.msg.value == 0 && ghostAyPrincipal256 <= max_uint128
        && saSusdsSoldAtTheBlocksRate(e, amount) <= to_mathint(ghostERC20Balances128[SUSDS_AY_CVL()][_SusdsAdapter])
        && (ghostPSM3RatePocket == PSM3_AY_CVL()
            || to_mathint(ghostERC20Allowances256[usdc][ghostPSM3RatePocket][PSM3_AY_CVL()]) >= to_mathint(amount));
}

// The block's rate within the adapter's premium bound, the rates its deposits take (SusdsAdapter._deploy's floor).
function saRateWithinThePremiumBound(env e) returns bool {
    return ghostPSM3RateAt[e.block.timestamp] * BPS_AY_CVL()
        <= PSM3_RATE_RAY() * (BPS_AY_CVL() + _SusdsAdapter.getMaxPremiumBps());
}

// The pocket's USDC the adapter reports, capped at the position's value.
function saRatePocketPayUpToTheValue(env e) returns uint256 {
    uint256 pocketPays = _SusdsAdapter.withdrawableNow(e);
    uint256 value = _SusdsAdapter.valuationInUSDC(e);
    return pocketPays < value ? pocketPays : value;
}
