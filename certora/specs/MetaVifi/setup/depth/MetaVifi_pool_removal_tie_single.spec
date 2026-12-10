// The PoolManager model's removal tie for the one currency lanes: the core's vpAMM position, read through its views.

methods {
    function _MetaVifi.poolFiatOf(bytes32) external returns (uint256) envfree;
    function _MetaVifi.poolRedemptionOf(bytes32) external returns (uint256) envfree;
}

// The position's two legs before a removal's liquidity write (temporary: written and read within one liquidity call)
persistent ghost mathint ghostPmRemovalFiatBefore;
persistent ghost mathint ghostPmRemovalRedemptionBefore;

// Whether the call removes liquidity from the core's vpAMM position (the pool of the currency's FT and RT); if so, the
// position's legs are read now, before the write.
function pmCoreRemovalBeforeCVL(address caller, address currency0, address currency1, mathint liquidityDelta)
    returns bool {
    bool coreRemoval = caller == _MetaVifi && liquidityDelta < 0
        && ((currency0 == ghostMvOneCurrencyFt && currency1 == ghostMvOneCurrencyRt)
            || (currency0 == ghostMvOneCurrencyRt && currency1 == ghostMvOneCurrencyFt));
    if (coreRemoval) {
        ghostPmRemovalFiatBefore = _MetaVifi.poolFiatOf(ghostMvCurrencyIdsElements[0]);
        ghostPmRemovalRedemptionBefore = _MetaVifi.poolRedemptionOf(ghostMvCurrencyIdsElements[0]);
    }
    return coreRemoval;
}

// The paid legs are what the position lost, each within one unit: v4 pays a removal its legs rounded down, and the
// floors of two parts of a sum are the floor of the sum or one less.
function pmCoreRemovalPaysItsLegsCVL(address currency0, mathint principal0, mathint principal1) returns bool {
    mathint fiatLeft = _MetaVifi.poolFiatOf(ghostMvCurrencyIdsElements[0]);
    mathint redemptionLeft = _MetaVifi.poolRedemptionOf(ghostMvCurrencyIdsElements[0]);
    mathint fiatPaid = currency0 == ghostMvOneCurrencyFt ? principal0 : principal1;
    mathint redemptionPaid = currency0 == ghostMvOneCurrencyFt ? principal1 : principal0;
    return fiatPaid + fiatLeft <= ghostPmRemovalFiatBefore && ghostPmRemovalFiatBefore <= fiatPaid + fiatLeft + 1
        && redemptionPaid + redemptionLeft <= ghostPmRemovalRedemptionBefore
        && ghostPmRemovalRedemptionBefore <= redemptionPaid + redemptionLeft + 1;
}
