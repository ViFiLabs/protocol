// The PoolManager model's removal tie for the depth slice: the depth harness's own vpAMM position, read through its
// views, for the one currency the rule names. The same tie as the core's one currency lanes, applied to the
// harness's position; it binds no more than the model's own trusted removal line.

// The currency the rule removes from; the rule names it before its call.
persistent ghost bytes32 ghostDepthTieId;

// The position's two legs before a removal's liquidity write (temporary: written and read within one liquidity call)
persistent ghost mathint ghostDepthTieFiatBefore;
persistent ghost mathint ghostDepthTieRedemptionBefore;

// Whether the call removes liquidity from the harness's vpAMM position (the pool of the named currency's FT and RT);
// if so, the position's legs are read now, before the write.
function pmCoreRemovalBeforeCVL(address caller, address currency0, address currency1, mathint liquidityDelta)
    returns bool {
    address ft = _AirlockDepth.fiatTokenOf(ghostDepthTieId);
    address rt = _AirlockDepth.redemptionTokenOf(ghostDepthTieId);
    bool coreRemoval = caller == _AirlockDepth && liquidityDelta < 0
        && ((currency0 == ft && currency1 == rt) || (currency0 == rt && currency1 == ft));
    if (coreRemoval) {
        uint256 redemptionBefore;
        uint256 fiatBefore;
        redemptionBefore, fiatBefore = _AirlockDepth.poolReserves(ghostDepthTieId);
        ghostDepthTieFiatBefore = fiatBefore;
        ghostDepthTieRedemptionBefore = redemptionBefore;
    }
    return coreRemoval;
}

// The paid legs are what the position lost, each within one unit: v4 pays a removal its legs rounded down, and the
// floors of two parts of a sum are the floor of the sum or one less.
function pmCoreRemovalPaysItsLegsCVL(address currency0, mathint principal0, mathint principal1) returns bool {
    address ft = _AirlockDepth.fiatTokenOf(ghostDepthTieId);
    uint256 redemptionLeft;
    uint256 fiatLeft;
    redemptionLeft, fiatLeft = _AirlockDepth.poolReserves(ghostDepthTieId);
    mathint fiatPaid = currency0 == ft ? principal0 : principal1;
    mathint redemptionPaid = currency0 == ft ? principal1 : principal0;
    return fiatPaid + fiatLeft <= ghostDepthTieFiatBefore && ghostDepthTieFiatBefore <= fiatPaid + fiatLeft + 1
        && redemptionPaid + redemptionLeft <= ghostDepthTieRedemptionBefore
        && ghostDepthTieRedemptionBefore <= redemptionPaid + redemptionLeft + 1;
}
