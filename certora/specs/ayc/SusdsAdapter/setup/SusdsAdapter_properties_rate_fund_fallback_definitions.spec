// The setup of the core's first ask of the sUSDS venue and of its fallback, as AycLib._tryVenue makes them: the part
// the core asks and the terms that leave each of the two pulls one refusal, over PSM3 at one rate per block.

// The part AycLib._tryVenue asks a venue for: the need, capped at the venue's counted value, then at the pay the
// venue reports it can make now when that report is not zero.
function saFundAskOfTheVenue(env e, uint256 need) returns uint256 {
    uint256 live = _SusdsAdapter.valuationInUSDC(e);
    uint256 withdrawable = _SusdsAdapter.withdrawableNow(e);
    uint256 pull = need < live ? need : live;
    return withdrawable != 0 && withdrawable < pull ? withdrawable : pull;
}

// The ask's terms: a part the venue can sell and the pocket can pay, which only the friction check refuses, and a
// whole the pocket lets PSM3 move from a position in whole raw units, which only the pocket's balance refuses.
function saFundAskTerms(env e, uint256 ask, uint256 live, address usdc, address core) returns bool {
    return saRateWithdrawalPromised(e, ask, usdc, core)
        && to_mathint(ghostERC20Balances128[usdc][ghostPSM3RatePocket]) >= to_mathint(ask)
        && (ghostPSM3RatePocket == PSM3_AY_CVL()
            || to_mathint(ghostERC20Allowances256[usdc][ghostPSM3RatePocket][PSM3_AY_CVL()]) >= to_mathint(live))
        && saSusdsInWholeUnits();
}
