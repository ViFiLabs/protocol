// The setup of the whole-pull property within the adapter's premium bound: the block's rate held inside
// SusdsAdapter.maxPremiumBps, the bound the adapter's deposits enforce (SusdsAdapter._deploy's minimum out).

// The block's rate at most par plus the adapter's maxPremiumBps: rate * BPS <= RAY * (BPS + maxPremiumBps).
function saWholePullRateWithinThePremiumBound(env e) returns bool {
    return ghostPSM3RateAt[e.block.timestamp] * BPS_AY_CVL()
        <= PSM3_RATE_RAY() * (BPS_AY_CVL() + _SusdsAdapter.getMaxPremiumBps());
}
