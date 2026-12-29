// The definitions and helper functions of the VifiKeeper paused calls spec, which imports this file: the six calls a
// pause stops in the keeper, and the two deadlines it reads from the core.

// The keeper's user calls into a currency's stable pool.
definition VK_STABLE_POOL_ENTRY(method f) returns bool =
    f.selector == sig:addLiquidity(bytes32, uint256, uint256, uint256).selector
    || f.selector == sig:requestRemoveLiquidity(bytes32, uint256).selector
    || f.selector == sig:removeLiquidity(bytes32, uint256, uint256).selector
    || f.selector == sig:claimBook(bytes32).selector
    || f.selector == sig:claimEscrow(bytes32).selector
    || f.selector == sig:sweepssAMM(bytes32).selector;

// Whether the core reports a pause of the whole protocol, or of this currency, at the call.
function vkPausedAt(env e, bytes32 id) returns bool {
    return to_mathint(e.block.timestamp) < ghostMvCvlPausedUntil256
        || to_mathint(e.block.timestamp) < to_mathint(mvPausedUntilOfCVL(id));
}

// Runs f for the currency id on free other arguments, and answers whether the keeper refused it.
function vkStablePoolEntryRefused(env e, method f, bytes32 id) returns bool {
    uint256 a;
    uint256 b;
    uint256 c;
    if (f.selector == sig:addLiquidity(bytes32, uint256, uint256, uint256).selector) {
        _VifiKeeper.addLiquidity@withrevert(e, id, a, b, c);
    } else if (f.selector == sig:requestRemoveLiquidity(bytes32, uint256).selector) {
        _VifiKeeper.requestRemoveLiquidity@withrevert(e, id, a);
    } else if (f.selector == sig:removeLiquidity(bytes32, uint256, uint256).selector) {
        _VifiKeeper.removeLiquidity@withrevert(e, id, a, b);
    } else if (f.selector == sig:claimBook(bytes32).selector) {
        _VifiKeeper.claimBook@withrevert(e, id);
    } else if (f.selector == sig:claimEscrow(bytes32).selector) {
        _VifiKeeper.claimEscrow@withrevert(e, id);
    } else {
        _VifiKeeper.sweepssAMM@withrevert(e, id);
    }
    return lastReverted;
}
