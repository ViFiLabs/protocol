// The setup of the venue slice's whole-value conf: a first venue that refuses a part of its value and holds all of it,
// over the pocket twin of the venue stand-in.

methods {
    function AycVenueStandIn.refusesPartOnFrictionAt(uint256) external returns (bool) envfree;
}

// The gas the call holds: every gasleft() read of one call answers it, so fund's floor is a condition named before
// the call (MV_FUND_ASK_FLOOR).
persistent ghost mathint ghostMvWholeValueGasLeft;

hook GAS uint256 g {
    require(to_mathint(g) == ghostMvWholeValueGasLeft,
        "SCOPE: one call's gasleft() reads answer one value, the gas it holds");
}

// The gas left covers the first venue's first ask, or fund refuses before it calls the venue.
function mvGasCoversTheFirstVenuesAsk() returns bool {
    return ghostMvWholeValueGasLeft >= MV_FUND_ASK_FLOOR(currentContract.ayc.params[_AycVenueA].readGas,
        currentContract.ayc.params[_AycVenueA].writeGas);
}

// The payout needs USDC past idle, and the first venue answers a value above that need, refuses to pay a part of it,
// and holds the whole of it in USDC.
function mvFirstVenueRefusesAPartAndHoldsItsValue(uint256 amount) returns bool {
    address token = _WaterfallMark.usdcToken();
    uint256 s = _AycVenueA.stateCount();
    mathint need = amount - balanceOfERC20CVL(token, _WaterfallMark);
    mathint value = _AycVenueA.valuationAt(s);
    return need > 0 && need < value && !_AycVenueA.refusesValuationAt(s) && !_AycVenueA.refusesWithdrawAt(s)
        && _AycVenueA.refusesPartOnFrictionAt(s) && to_mathint(balanceOfERC20CVL(token, _AycVenueA)) >= value;
}
