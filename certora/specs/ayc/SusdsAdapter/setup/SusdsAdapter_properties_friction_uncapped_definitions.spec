// The sUSDS venue's whole value, uncapped: its sUSDS on the shared ledger previewed to USDC through PSM3 at the
// block's rate, as SusdsAdapter._grossValueUSD reads it, here read from the rule's side.
function susdsUncappedValueAyCVL(env e) returns mathint {
    mathint bal = ghostERC20Balances128[SUSDS_AY_CVL()][_SusdsAdapter];
    if (bal == 0) {
        return 0;
    }
    return quotePSM3RateCVL(e, ghostPSM3RateSusds, ghostPSM3RateUsdc, require_uint256(bal), false);
}
