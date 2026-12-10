// The PoolManager model's removal tie for the two currency lanes: the core's vpAMM position of the pinned currency
// whose FT and RT the pool pairs, read through the core's views.

methods {
    function _MetaVifi.poolFiatOf(bytes32) external returns (uint256) envfree;
    function _MetaVifi.poolRedemptionOf(bytes32) external returns (uint256) envfree;
}

// The removal's currency and its position's two legs before the liquidity write (temporary: written and read within
// one liquidity call)
persistent ghost bytes32 ghostPmRemovalId;
persistent ghost mathint ghostPmRemovalFiatBefore;
persistent ghost mathint ghostPmRemovalRedemptionBefore;

// Whether the call removes liquidity from a pinned currency's vpAMM position (the pool of its FT and RT, in either
// order); if so, that currency and the position's legs are read now, before the write.
function pmCoreRemovalBeforeCVL(address caller, address currency0, address currency1, mathint liquidityDelta)
    returns bool {
    bytes32 one = ghostMvCurrencyIdOne;
    bytes32 two = ghostMvCurrencyIdTwo;
    bool pairsOne = (currency0 == ghostMvCurrencyFt[one] && currency1 == ghostMvCurrencyRt[one])
        || (currency0 == ghostMvCurrencyRt[one] && currency1 == ghostMvCurrencyFt[one]);
    bool pairsTwo = (currency0 == ghostMvCurrencyFt[two] && currency1 == ghostMvCurrencyRt[two])
        || (currency0 == ghostMvCurrencyRt[two] && currency1 == ghostMvCurrencyFt[two]);
    bool coreRemoval = caller == _MetaVifi && liquidityDelta < 0 && (pairsOne || pairsTwo);
    bytes32 id = pairsOne ? one : two;
    if (coreRemoval) {
        ghostPmRemovalId = id;
        ghostPmRemovalFiatBefore = _MetaVifi.poolFiatOf(id);
        ghostPmRemovalRedemptionBefore = _MetaVifi.poolRedemptionOf(id);
    }
    return coreRemoval;
}

// The paid legs are what the position lost, each within one unit: v4 pays a removal its legs rounded down, and the
// floors of two parts of a sum are the floor of the sum or one less.
function pmCoreRemovalPaysItsLegsCVL(address currency0, mathint principal0, mathint principal1) returns bool {
    bytes32 id = ghostPmRemovalId;
    mathint fiatLeft = _MetaVifi.poolFiatOf(id);
    mathint redemptionLeft = _MetaVifi.poolRedemptionOf(id);
    mathint fiatPaid = currency0 == ghostMvCurrencyFt[id] ? principal0 : principal1;
    mathint redemptionPaid = currency0 == ghostMvCurrencyFt[id] ? principal1 : principal0;
    return fiatPaid + fiatLeft <= ghostPmRemovalFiatBefore && ghostPmRemovalFiatBefore <= fiatPaid + fiatLeft + 1
        && redemptionPaid + redemptionLeft <= ghostPmRemovalRedemptionBefore
        && ghostPmRemovalRedemptionBefore <= redemptionPaid + redemptionLeft + 1;
}
