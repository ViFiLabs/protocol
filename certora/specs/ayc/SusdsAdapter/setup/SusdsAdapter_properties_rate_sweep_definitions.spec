// The setup of the sUSDS sweep at one PSM3 rate: the core's sweep of a venue with no basis, as its delisting makes it,
// and the terms under which PSM3 can sell the whole sUSDS and pay the core what it is worth.

// A venue with no basis, swept by the core, as the delisting's gate and its call require.
function requireASusdsSweepByTheCore(env e) {
    require(ghostAyPrincipal256 == 0, "SCOPE: a venue with no basis, as the core's delisting gate requires");
    require(e.msg.sender == _SusdsAdapter.metaVifi(), "SCOPE: the core sweeps the venue, as its delisting does");
}

// The sale's terms: PSM3's conversion of the whole sUSDS fits 256 bits, and the pocket holds the worth in USDC and
// lets PSM3 move it, or the pocket is PSM3 itself.
function saSweepTerms(env e, mathint worth, address usdc) returns bool {
    mathint held = ghostERC20Balances128[SUSDS_AY_CVL()][_SusdsAdapter];
    return held * ghostPSM3RateAt[e.block.timestamp] <= max_uint256
        && to_mathint(ghostERC20Balances128[usdc][ghostPSM3RatePocket]) >= worth
        && (ghostPSM3RatePocket == PSM3_AY_CVL()
            || to_mathint(ghostERC20Allowances256[usdc][ghostPSM3RatePocket][PSM3_AY_CVL()]) >= worth);
}
