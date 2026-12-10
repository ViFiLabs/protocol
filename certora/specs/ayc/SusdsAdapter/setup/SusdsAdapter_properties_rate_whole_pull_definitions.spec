// The setup of the whole-pull properties at one PSM3 rate: the terms of the core's pull of the position's whole
// counted value, and the position held in whole raw USDC units at par.

// The core asks, with no ether, the basis within USDC's width, for an amount that PSM3's pocket holds and lets PSM3
// move, or that PSM3 holds itself when it is its own pocket.
function saWholePullPocketPays(env e, uint256 amount, address usdc, address core) returns bool {
    return amount > 0 && e.msg.sender == core && e.msg.value == 0 && ghostAyPrincipal256 <= max_uint128
        && to_mathint(ghostERC20Balances128[usdc][ghostPSM3RatePocket]) >= to_mathint(amount)
        && (ghostPSM3RatePocket == PSM3_AY_CVL()
            || to_mathint(ghostERC20Allowances256[usdc][ghostPSM3RatePocket][PSM3_AY_CVL()]) >= to_mathint(amount));
}

// The adapter's sUSDS is a whole number of raw USDC units at par, 1e12 wei each.
function saSusdsInWholeUnits() returns bool {
    return ghostERC20Balances128[SUSDS_AY_CVL()][_SusdsAdapter] % USDC_TO_SUSDS_AY_CVL() == 0;
}
