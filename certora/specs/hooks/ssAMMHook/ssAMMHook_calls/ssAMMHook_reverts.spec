// When the stable pool and its hook refuse a call, entry by entry, and a rent settlement that never fails. Own file: by topic only.

import "../ssAMMHook_invariants/ssAMMHook_valid_state.spec";
import "../setup/ssAMMHook_solo.spec";

// The scene's neighbour models, bound at every setup.
override function setupssAMMHookModels() {
    setupssAMMHookNeighbours();
}

// SS-RV-01: the stable pool's hook refuses every beforeAddLiquidity call.
rule rvSsBeforeAddLiquidityRefusesEveryCall(env e, address sender, PoolIdLibrary.PoolKey key,
    Hooks.ModifyLiquidityParams params, bytes hookData)
{
    setupssAMMHookValidState(e);

    _ssAMMHook.beforeAddLiquidity@withrevert(e, sender, key, params, hookData);
    bool reverted = lastReverted;

    assert(reverted, "no position is added to the pool past the hook's own deposit door");
}

// SS-RV-02: the stable pool's hook refuses every beforeRemoveLiquidity call.
rule rvSsBeforeRemoveLiquidityRefusesEveryCall(env e, address sender, PoolIdLibrary.PoolKey key,
    Hooks.ModifyLiquidityParams params, bytes hookData)
{
    setupssAMMHookValidState(e);

    _ssAMMHook.beforeRemoveLiquidity@withrevert(e, sender, key, params, hookData);
    bool reverted = lastReverted;

    assert(reverted, "no position leaves the pool past the hook's own exit doors");
}

// SS-RV-03: the stable pool's hook refuses every afterInitialize call, a callback it does not implement.
rule rvSsAfterInitializeRefusesEveryCall(env e, address sender, PoolIdLibrary.PoolKey key, uint160 sqrtPriceX96,
    int24 tick)
{
    setupssAMMHookValidState(e);

    _ssAMMHook.afterInitialize@withrevert(e, sender, key, sqrtPriceX96, tick);
    bool reverted = lastReverted;

    assert(reverted, "the hook implements no callback after a pool opens");
}

// SS-RV-04: the stable pool's hook refuses every afterAddLiquidity call, a callback it does not implement.
rule rvSsAfterAddLiquidityRefusesEveryCall(env e, address sender, PoolIdLibrary.PoolKey key,
    Hooks.ModifyLiquidityParams params, BalanceDeltaLibrary.BalanceDelta delta,
    BalanceDeltaLibrary.BalanceDelta feesAccrued, bytes hookData)
{
    setupssAMMHookValidState(e);

    _ssAMMHook.afterAddLiquidity@withrevert(e, sender, key, params, delta, feesAccrued, hookData);
    bool reverted = lastReverted;

    assert(reverted, "the hook implements no callback after an addition");
}

// SS-RV-05: the stable pool's hook refuses every afterRemoveLiquidity call, a callback it does not implement.
rule rvSsAfterRemoveLiquidityRefusesEveryCall(env e, address sender, PoolIdLibrary.PoolKey key,
    Hooks.ModifyLiquidityParams params, BalanceDeltaLibrary.BalanceDelta delta,
    BalanceDeltaLibrary.BalanceDelta feesAccrued, bytes hookData)
{
    setupssAMMHookValidState(e);

    _ssAMMHook.afterRemoveLiquidity@withrevert(e, sender, key, params, delta, feesAccrued, hookData);
    bool reverted = lastReverted;

    assert(reverted, "the hook implements no callback after a removal");
}

// SS-RV-06: the stable pool's hook refuses every afterSwap call, a callback it does not implement.
rule rvSsAfterSwapRefusesEveryCall(env e, address sender, PoolIdLibrary.PoolKey key, Hooks.SwapParams params,
    BalanceDeltaLibrary.BalanceDelta delta, bytes hookData)
{
    setupssAMMHookValidState(e);

    _ssAMMHook.afterSwap@withrevert(e, sender, key, params, delta, hookData);
    bool reverted = lastReverted;

    assert(reverted, "the hook implements no callback after a swap");
}

// SS-RV-07: the stable pool's hook refuses every beforeDonate call, a callback it does not implement.
rule rvSsBeforeDonateRefusesEveryCall(env e, address sender, PoolIdLibrary.PoolKey key, uint256 amount0,
    uint256 amount1, bytes hookData)
{
    setupssAMMHookValidState(e);

    _ssAMMHook.beforeDonate@withrevert(e, sender, key, amount0, amount1, hookData);
    bool reverted = lastReverted;

    assert(reverted, "the hook implements no callback before a donation");
}

// SS-RV-08: the stable pool's hook refuses every afterDonate call, a callback it does not implement.
rule rvSsAfterDonateRefusesEveryCall(env e, address sender, PoolIdLibrary.PoolKey key, uint256 amount0,
    uint256 amount1, bytes hookData)
{
    setupssAMMHookValidState(e);

    _ssAMMHook.afterDonate@withrevert(e, sender, key, amount0, amount1, hookData);
    bool reverted = lastReverted;

    assert(reverted, "the hook implements no callback after a donation");
}

// SS-RV-09: the stable pool's hook refuses every unlockCallback call, whatever data it carries.
rule rvSsUnlockCallbackRefusesEveryCall(env e, bytes data) {
    setupssAMMHookValidState(e);

    _ssAMMHook.unlockCallback@withrevert(e, data);
    bool reverted = lastReverted;

    assert(reverted, "the hook runs no work of its own inside a PoolManager lock");
}

// SS-RV-10: the stable pool refuses a deposit from any caller but the protocol.
rule rvSsAddLiquidityRefusesACallerOtherThanTheCore(env e, BaseCustomAccounting.AddLiquidityParams params) {
    setupssAMMHookValidState(e);

    bool callerNotCore = e.msg.sender != ghostSsCore;

    _ssAMMHook.addLiquidity@withrevert(e, params);
    bool reverted = lastReverted;

    assert(callerNotCore => reverted, "a deposit reaches the pool only through the core");
}

// SS-RV-11: the stable pool refuses a deposit with a zero amount of either token.
rule rvSsAddLiquidityRefusesADepositMissingALeg(env e, BaseCustomAccounting.AddLiquidityParams params) {
    setupssAMMHookValidState(e);

    bool aLegIsEmpty = params.amount0Desired == 0 || params.amount1Desired == 0;

    _ssAMMHook.addLiquidity@withrevert(e, params);
    bool reverted = lastReverted;

    assert(aLegIsEmpty => reverted, "every deposit brings both currencies of the pool");
}

// SS-RV-12: the stable pool refuses a deposit that names no owner for the shares it would mint.
rule rvSsAddLiquidityRefusesTheZeroOwner(env e, BaseCustomAccounting.AddLiquidityParams params) {
    setupssAMMHookValidState(e);

    bool ownerIsZero = params.userInputSalt == to_bytes32(0);

    _ssAMMHook.addLiquidity@withrevert(e, params);
    bool reverted = lastReverted;

    assert(ownerIsZero => reverted, "no share is credited to the zero address");
}

// SS-RV-13: the stable pool refuses a withdrawal request from any caller but the protocol.
rule rvSsRequestRemoveLiquidityRefusesACallerOtherThanTheCore(env e, address owner, uint256 sharesOut) {
    setupssAMMHookValidState(e);

    bool callerNotCore = e.msg.sender != ghostSsCore;

    _ssAMMHook.requestRemoveLiquidity@withrevert(e, owner, sharesOut);
    bool reverted = lastReverted;

    assert(callerNotCore => reverted, "a withdrawal starts only through the core");
}

// SS-RV-14: the stable pool refuses a withdrawal request of no shares or of more than the owner's active shares.
rule rvSsRequestRemoveLiquidityRefusesNoSharesOrMoreThanTheOwnerHolds(env e, address owner, uint256 sharesOut) {
    setupssAMMHookValidState(e);

    bool amountOutOfReach = sharesOut == 0 || to_mathint(sharesOut) > ghostSsShares256[owner];

    _ssAMMHook.requestRemoveLiquidity@withrevert(e, owner, sharesOut);
    bool reverted = lastReverted;

    assert(amountOutOfReach => reverted, "an owner asks to withdraw some of their own active shares only");
}

// SS-RV-15: the stable pool refuses a withdrawal payout to any caller but the protocol.
rule rvSsRemoveLiquidityRefusesACallerOtherThanTheCore(env e, BaseCustomAccounting.RemoveLiquidityParams params) {
    setupssAMMHookValidState(e);

    bool callerNotCore = e.msg.sender != ghostSsCore;

    _ssAMMHook.removeLiquidity@withrevert(e, params);
    bool reverted = lastReverted;

    assert(callerNotCore => reverted, "a withdrawal is paid only through the core");
}

// SS-RV-16: the stable pool refuses a withdrawal payout to an owner with no pending shares.
rule rvSsRemoveLiquidityRefusesAnOwnerWithNothingPending(env e, address owner,
    BaseCustomAccounting.RemoveLiquidityParams params)
{
    setupssAMMHookValidState(e);

    bool nothingPending = params.userInputSalt == to_bytes32(owner) && ghostSsPendingShares256[owner] == 0;

    _ssAMMHook.removeLiquidity@withrevert(e, params);
    bool reverted = lastReverted;

    assert(nothingPending => reverted, "only shares an owner asked to withdraw are paid out");
}

// SS-RV-17: the stable pool refuses a withdrawal payout before the owner's commitment lock has run out.
rule rvSsRemoveLiquidityRefusesBeforeTheCommitmentLockEnds(env e, address owner,
    BaseCustomAccounting.RemoveLiquidityParams params)
{
    setupssAMMHookValidState(e);

    bool stillLocked = params.userInputSalt == to_bytes32(owner) && e.block.timestamp < ghostSsUnlockAt256[owner];

    _ssAMMHook.removeLiquidity@withrevert(e, params);
    bool reverted = lastReverted;

    assert(stillLocked => reverted, "pending shares stay in the pool until their lock runs out");
}

// SS-RV-18: the stable pool refuses to close a book for any caller but the protocol.
rule rvSsClaimBookRefusesACallerOtherThanTheCore(env e, address owner) {
    setupssAMMHookValidState(e);

    bool callerNotCore = e.msg.sender != ghostSsCore;

    _ssAMMHook.claimBook@withrevert(e, owner);
    bool reverted = lastReverted;

    assert(callerNotCore => reverted, "a book is closed only through the core");
}

// SS-RV-19: the stable pool refuses to close the book of an owner holding no share, active or pending.
rule rvSsClaimBookRefusesAnOwnerWithNoShares(env e, address owner) {
    setupssAMMHookValidState(e);

    bool holdsNothing = ghostSsShares256[owner] + ghostSsPendingShares256[owner] == 0;

    _ssAMMHook.claimBook@withrevert(e, owner);
    bool reverted = lastReverted;

    assert(holdsNothing => reverted, "a book pays out only to an owner who holds shares");
}

// SS-RV-20: the stable pool refuses a sweep from any caller but the protocol.
rule rvSsSweepRefusesACallerOtherThanTheCore(env e, address to0, address to1) {
    setupssAMMHookValidState(e);

    bool callerNotCore = e.msg.sender != ghostSsCore;

    _ssAMMHook.sweep@withrevert(e, to0, to1);
    bool reverted = lastReverted;

    assert(callerNotCore => reverted, "the pool's leftovers are swept only through the core");
}

// SS-RV-21: the stable pool refuses to settle rent for any caller but the protocol.
rule rvSsSettleRentRefusesACallerOtherThanTheCore(env e, address holder) {
    setupssAMMHookValidState(e);

    bool callerNotCore = e.msg.sender != ghostSsCore;

    _ssAMMHook.settleRent@withrevert(e, holder);
    bool reverted = lastReverted;

    assert(callerNotCore => reverted, "rent is settled only by the core that pays it");
}

// SS-RV-26: the stable pool refuses a deposit whose owner salt has bits beyond an address.
rule rvSsAddLiquidityRefusesASaltNamingNoAddress(env e, BaseCustomAccounting.AddLiquidityParams params) {
    setupssAMMHookValidState(e);

    uint256 saltWord;
    require(to_bytes32(saltWord) == params.userInputSalt, "SAFE: names the salt's own 256 bit word");
    bool saltTooWide = saltWord > max_uint160;

    _ssAMMHook.addLiquidity@withrevert(e, params);
    bool reverted = lastReverted;

    assert(saltTooWide => reverted, "no share is credited to a truncated owner");
}

// SS-RV-27: the stable pool refuses a withdrawal payout whose owner salt has bits beyond an address.
rule rvSsRemoveLiquidityRefusesASaltNamingNoAddress(env e, BaseCustomAccounting.RemoveLiquidityParams params) {
    setupssAMMHookValidState(e);

    uint256 saltWord;
    require(to_bytes32(saltWord) == params.userInputSalt, "SAFE: names the salt's own 256 bit word");
    bool saltTooWide = saltWord > max_uint160;

    _ssAMMHook.removeLiquidity@withrevert(e, params);
    bool reverted = lastReverted;

    assert(saltTooWide => reverted, "no payout goes to a truncated owner");
}

// SS-RV-31: the protocol's valueless settlement of a holder's rent never fails while that rent fits in 256 bits.
rule rvSsSettleRentFromTheCoreCompletes(env e, address holder) {
    setupssAMMHookValidState(e);

    mathint index = ghostMvCvlRentIndex256[ghostSsCurrencyId];
    mathint earned = ghostSsShares256[holder] * index / 10^18;
    bool fromTheCore = e.msg.sender == ghostSsCore && e.msg.value == 0;
    bool rentFits = ghostSsRentPendingOf256[holder] + earned <= max_uint256;

    _ssAMMHook.settleRent@withrevert(e, holder);
    bool reverted = lastReverted;

    assert(fromTheCore && rentFits => !reverted, "the core can always settle a holder's rent that fits its width");
}

// SS-RV-32: a stable pool swap whose specified amount is past the curve's bound is refused.
// NOTE: The specified amount is read in WAD (18 decimals).
rule rvSsSwapRefusesASpecifiedAmountPastTheBoundInWad(env e, address sender, PoolIdLibrary.PoolKey key,
    Hooks.SwapParams params, bytes hookData)
{
    setupssAMMHookValidState(e);

    bool exactInput = params.amountSpecified < 0;
    mathint size = exactInput ? 0 - params.amountSpecified : to_mathint(params.amountSpecified);
    mathint scale = exactInput == params.zeroForOne ? ghostSsWadScaleZero64 : ghostSsWadScaleOne64;
    bool pastTheBound = size * scale > 170141183460469231731687303715884105727;

    _ssAMMHook.beforeSwap@withrevert(e, sender, key, params, hookData);
    bool reverted = lastReverted;

    assert(pastTheBound => reverted, "no swap past the curve's bound in WAD gets through");
}

// SS-RV-35: a swap is refused when its solved reserve, even three units higher, leaves the invariant short.
// NOTE: The four short answers are the model's, unshown for the real curve.
rule rvSsSwapRefusesASolveStillShortAfterThreeWei(env e, address sender, PoolIdLibrary.PoolKey key,
    Hooks.SwapParams params, bytes hookData)
{
    setupssAMMHookValidState(e);

    bool exactInput = params.amountSpecified < 0;
    mathint size = exactInput ? 0 - params.amountSpecified : to_mathint(params.amountSpecified);
    mathint scaleIn = params.zeroForOne ? ghostSsWadScaleZero64 : ghostSsWadScaleOne64;
    mathint scaleOut = params.zeroForOne ? ghostSsWadScaleOne64 : ghostSsWadScaleZero64;
    mathint inWad = (params.zeroForOne ? ghostSsReserveZero128 : ghostSsReserveOne128) * scaleIn;
    mathint outWad = (params.zeroForOne ? ghostSsReserveOne128 : ghostSsReserveZero128) * scaleOut;
    uint256 a = _ssAMMHook.amplification();
    // SAFE: the casts drop only values past 256 bits, each of which the swap refuses itself (size, reserve, raise).
    uint256 dBefore = ghostSsAMMMathD(require_uint256(inWad), require_uint256(outWad), a);
    uint256 known = require_uint256(exactInput ? inWad + size * scaleIn : outWad - size * scaleOut);
    mathint first = ghostSsAMMMathY(known, dBefore, a);
    bool stillShort = ghostSsAMMMathD(known, require_uint256(first), a) < dBefore
        && ghostSsAMMMathD(known, require_uint256(first + 1), a) < dBefore
        && ghostSsAMMMathD(known, require_uint256(first + 2), a) < dBefore
        && ghostSsAMMMathD(known, require_uint256(first + 3), a) < dBefore;

    _ssAMMHook.beforeSwap@withrevert(e, sender, key, params, hookData);
    bool reverted = lastReverted;

    assert(stillShort => reverted, "a solve that three more wei still leave short of the invariant is refused");
}
