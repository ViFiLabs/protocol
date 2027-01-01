// When the stable pool and its hook refuse a call, entry by entry, and the rent settlement and ripe payout that go
// through, as does the theta read. Own file: by topic only.

import "../ssAMMHook_invariants/ssAMMHook_valid_state.spec";
import "../setup/ssAMMHook_solo.spec";

// The scene's neighbour models, bound at every setup.
override function setupssAMMHookModels() {
    setupssAMMHookNeighbours();
}

// --- definitions ---

// The owner's payout fits the code's widths: the share supply within 256 bits, each leg's slice within int128.
definition ssPayoutFits(address owner) returns bool =
    SS_SHARE_SUPPLY() <= max_uint256
    && (SS_SHARE_SUPPLY() == 0 ? 0 : ghostSsReserveZero128 * ghostSsPendingShares256[owner] / SS_SHARE_SUPPLY())
        <= 2^127 - 1
    && (SS_SHARE_SUPPLY() == 0 ? 0 : ghostSsReserveOne128 * ghostSsPendingShares256[owner] / SS_SHARE_SUPPLY())
        <= 2^127 - 1;

// The holder's pending rent plus all its shares earned at the core's index fits 256 bits, a bound settleRent keeps.
definition ssRentFits(address holder) returns bool =
    ghostSsRentPendingOf256[holder] + ghostSsShares256[holder] * ghostMvCvlRentIndex256[ghostSsCurrencyId] / 10^18
        <= max_uint256;

// SS-RV-01: the stable pool's hook refuses every before-addition call.
rule rvSsBeforeAddLiquidityRefusesEveryCall(env e, address sender, PoolIdLibrary.PoolKey key,
    Hooks.ModifyLiquidityParams params, bytes hookData)
{
    setupssAMMHookValidState(e);

    _ssAMMHook.beforeAddLiquidity@withrevert(e, sender, key, params, hookData);
    bool reverted = lastReverted;

    assert(reverted, "no position is added to the pool past the hook's own deposit door");
}

// SS-RV-02: the stable pool's hook refuses every before-removal call.
rule rvSsBeforeRemoveLiquidityRefusesEveryCall(env e, address sender, PoolIdLibrary.PoolKey key,
    Hooks.ModifyLiquidityParams params, bytes hookData)
{
    setupssAMMHookValidState(e);

    _ssAMMHook.beforeRemoveLiquidity@withrevert(e, sender, key, params, hookData);
    bool reverted = lastReverted;

    assert(reverted, "no position leaves the pool past the hook's own exit doors");
}

// SS-RV-03: the stable pool's hook refuses every after-initialization call, a callback it does not implement.
rule rvSsAfterInitializeRefusesEveryCall(env e, address sender, PoolIdLibrary.PoolKey key, uint160 sqrtPriceX96,
    int24 tick)
{
    setupssAMMHookValidState(e);

    _ssAMMHook.afterInitialize@withrevert(e, sender, key, sqrtPriceX96, tick);
    bool reverted = lastReverted;

    assert(reverted, "the hook implements no callback after a pool opens");
}

// SS-RV-04: the stable pool's hook refuses every after-addition call, a callback it does not implement.
rule rvSsAfterAddLiquidityRefusesEveryCall(env e, address sender, PoolIdLibrary.PoolKey key,
    Hooks.ModifyLiquidityParams params, BalanceDeltaLibrary.BalanceDelta delta,
    BalanceDeltaLibrary.BalanceDelta feesAccrued, bytes hookData)
{
    setupssAMMHookValidState(e);

    _ssAMMHook.afterAddLiquidity@withrevert(e, sender, key, params, delta, feesAccrued, hookData);
    bool reverted = lastReverted;

    assert(reverted, "the hook implements no callback after an addition");
}

// SS-RV-05: the stable pool's hook refuses every after-removal call, a callback it does not implement.
rule rvSsAfterRemoveLiquidityRefusesEveryCall(env e, address sender, PoolIdLibrary.PoolKey key,
    Hooks.ModifyLiquidityParams params, BalanceDeltaLibrary.BalanceDelta delta,
    BalanceDeltaLibrary.BalanceDelta feesAccrued, bytes hookData)
{
    setupssAMMHookValidState(e);

    _ssAMMHook.afterRemoveLiquidity@withrevert(e, sender, key, params, delta, feesAccrued, hookData);
    bool reverted = lastReverted;

    assert(reverted, "the hook implements no callback after a removal");
}

// SS-RV-06: the stable pool's hook refuses every after-swap call, a callback it does not implement.
rule rvSsAfterSwapRefusesEveryCall(env e, address sender, PoolIdLibrary.PoolKey key, Hooks.SwapParams params,
    BalanceDeltaLibrary.BalanceDelta delta, bytes hookData)
{
    setupssAMMHookValidState(e);

    _ssAMMHook.afterSwap@withrevert(e, sender, key, params, delta, hookData);
    bool reverted = lastReverted;

    assert(reverted, "the hook implements no callback after a swap");
}

// SS-RV-07: the stable pool's hook refuses every before-donation call, a callback it does not implement.
rule rvSsBeforeDonateRefusesEveryCall(env e, address sender, PoolIdLibrary.PoolKey key, uint256 amount0,
    uint256 amount1, bytes hookData)
{
    setupssAMMHookValidState(e);

    _ssAMMHook.beforeDonate@withrevert(e, sender, key, amount0, amount1, hookData);
    bool reverted = lastReverted;

    assert(reverted, "the hook implements no callback before a donation");
}

// SS-RV-08: the stable pool's hook refuses every after-donation call, a callback it does not implement.
rule rvSsAfterDonateRefusesEveryCall(env e, address sender, PoolIdLibrary.PoolKey key, uint256 amount0,
    uint256 amount1, bytes hookData)
{
    setupssAMMHookValidState(e);

    _ssAMMHook.afterDonate@withrevert(e, sender, key, amount0, amount1, hookData);
    bool reverted = lastReverted;

    assert(reverted, "the hook implements no callback after a donation");
}

// SS-RV-09: the stable pool's hook refuses every unlock call, whatever data it carries.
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

// SS-RV-12: the stable pool refuses a deposit that names no owner for its shares.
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

// SS-RV-14: the stable pool refuses withdrawal requests for zero shares or above the owner's active shares.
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

    bool fromTheCore = ssCalledByTheCore(e);

    _ssAMMHook.removeLiquidity@withrevert(e, params);
    bool reverted = lastReverted;

    assert(!fromTheCore => reverted, "a withdrawal is paid only through the core");
}

// SS-RV-16: the stable pool refuses a withdrawal payout to an owner with no pending shares.
rule rvSsRemoveLiquidityRefusesAnOwnerWithNothingPending(env e, address owner,
    BaseCustomAccounting.RemoveLiquidityParams params)
{
    setupssAMMHookValidState(e);

    require(params.userInputSalt == to_bytes32(owner), "SCOPE: the salt names the owner the payout reaches");
    bool hasPending = ssOwnerHasSharesPending(owner);

    _ssAMMHook.removeLiquidity@withrevert(e, params);
    bool reverted = lastReverted;

    assert(!hasPending => reverted, "only shares an owner asked to withdraw are paid out");
}

// SS-RV-17: the stable pool refuses a withdrawal payout before the owner's commitment lock has run out.
rule rvSsRemoveLiquidityRefusesBeforeTheCommitmentLockEnds(env e, address owner,
    BaseCustomAccounting.RemoveLiquidityParams params)
{
    setupssAMMHookValidState(e);

    require(params.userInputSalt == to_bytes32(owner), "SCOPE: the salt names the owner the payout reaches");
    bool lockHasRun = ssOwnerLockHasRun(e, owner);

    _ssAMMHook.removeLiquidity@withrevert(e, params);
    bool reverted = lastReverted;

    assert(!lockHasRun => reverted, "pending shares stay in the pool until their lock runs out");
}

// SS-RV-18: the stable pool refuses to close a book for any caller but the protocol.
rule rvSsClaimBookRefusesACallerOtherThanTheCore(env e, address owner) {
    setupssAMMHookValidState(e);

    bool fromTheCore = ssCalledByTheCore(e);

    _ssAMMHook.claimBook@withrevert(e, owner);
    bool reverted = lastReverted;

    assert(!fromTheCore => reverted, "a book is closed only through the core");
}

// SS-RV-19: the stable pool refuses to close the book of an owner with no shares.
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

    bool fromTheCore = ssCalledByTheCore(e);

    _ssAMMHook.settleRent@withrevert(e, holder);
    bool reverted = lastReverted;

    assert(!fromTheCore => reverted, "rent is settled only by the core that pays it");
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

// SS-RV-31: the protocol's ether-free rent settlement never fails while the rent fits in 256 bits.
rule rvSsSettleRentFromTheCoreCompletes(env e, address holder) {
    setupssAMMHookValidState(e);

    require(ssRentFits(holder), "SCOPE: rent within 256 bits, a bound and no refusal: the code's sum nets the debt");
    require ssCalledByTheCore(e);
    require ssNoEtherSent(e);

    _ssAMMHook.settleRent@withrevert(e, holder);

    assert(!lastReverted, "the core can always settle a holder's rent that fits its width");
}

// SS-RV-31a: the stable pool refuses a rent settlement that carries ether.
rule rvSsSettleRentRefusesEther(env e, address holder) {
    setupssAMMHookValidState(e);

    bool noEther = ssNoEtherSent(e);

    _ssAMMHook.settleRent@withrevert(e, holder);
    bool reverted = lastReverted;

    assert(!noEther => reverted, "settleRent is not payable");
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

// SS-RV-35: a swap whose solved reserve leaves the invariant short, even three units higher, is refused.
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

// SS-RV-36: the protocol's payout to a ripe owner, without ether or minimums, never fails within limits.
// NOTE: Within limits: the deadline is ahead, each payout is at most 2^127 - 1, the share supply fits 256 bits.
rule rvSsRemoveLiquidityCompletesForARipeOwner(env e, address owner,
    BaseCustomAccounting.RemoveLiquidityParams params)
{
    setupssAMMHookValidState(e);
    require(params.userInputSalt == to_bytes32(owner), "SCOPE: the salt names the owner the payout reaches");
    require(params.amount0Min == 0 && params.amount1Min == 0, "SCOPE: a payout that names no minimums");
    require ssCalledByTheCore(e);
    require ssNoEtherSent(e);
    require ssOwnerIsNamed(owner);
    require ssOwnerHasSharesPending(owner);
    require ssOwnerLockHasRun(e, owner);
    require ssDeadlineNotPast(e, params.deadline);
    require ssPayoutFits(owner);

    _ssAMMHook.removeLiquidity@withrevert(e, params);

    assert(!lastReverted, "a ripe owner's payout within the code's widths completes");
}

// SS-RV-36a: the stable pool refuses payouts over 127 bits or priced against shares over 256 bits.
rule rvSsRemoveLiquidityRefusesAPayoutPastTheCodesWidths(env e, address owner,
    BaseCustomAccounting.RemoveLiquidityParams params)
{
    setupssAMMHookValidState(e);
    require(params.userInputSalt == to_bytes32(owner), "SCOPE: the salt names the owner the payout reaches");

    bool fits = ssPayoutFits(owner);

    _ssAMMHook.removeLiquidity@withrevert(e, params);
    bool reverted = lastReverted;

    assert(!fits => reverted, "a payout past int128 or a share supply past 256 bits reverts");
}

// SS-RV-36c: the stable pool refuses a withdrawal payout whose deadline has passed.
rule rvSsRemoveLiquidityRefusesAPastDeadline(env e, BaseCustomAccounting.RemoveLiquidityParams params) {
    setupssAMMHookValidState(e);

    bool deadlineAhead = ssDeadlineNotPast(e, params.deadline);

    _ssAMMHook.removeLiquidity@withrevert(e, params);
    bool reverted = lastReverted;

    assert(!deadlineAhead => reverted, "a payout past its deadline is refused");
}

// SS-RV-36d: the stable pool refuses a withdrawal payout whose owner salt is the zero word.
rule rvSsRemoveLiquidityRefusesTheZeroOwner(env e, address owner, BaseCustomAccounting.RemoveLiquidityParams params) {
    setupssAMMHookValidState(e);
    require(params.userInputSalt == to_bytes32(owner), "SCOPE: the salt names the owner the payout reaches");

    bool named = ssOwnerIsNamed(owner);

    _ssAMMHook.removeLiquidity@withrevert(e, params);
    bool reverted = lastReverted;

    assert(!named => reverted, "no payout goes to the zero owner");
}

// SS-RV-40: the stable pool refuses a book closure that carries ether.
rule rvSsClaimBookRefusesEther(env e, address owner) {
    setupssAMMHookValidState(e);

    bool noEther = ssNoEtherSent(e);

    _ssAMMHook.claimBook@withrevert(e, owner);
    bool reverted = lastReverted;

    assert(!noEther => reverted, "claimBook is not payable");
}

// SS-RV-39: the stable pool's hook refuses a read of claimable rent that carries ether.
rule rvSsClaimableRentRefusesEther(env e, address holder) {
    setupssAMMHookValidState(e);

    bool noEther = ssNoEtherSent(e);

    _ssAMMHook.claimableRent@withrevert(e, holder);
    bool reverted = lastReverted;

    assert(!noEther => reverted, "claimableRent is a view, not payable");
}

// SS-RV-24a: the stable pool's hook refuses a binding that carries ether.
// NOTE: No setup: bindCurrency is not payable, so the refusal holds in every state, bound or not.
rule rvSsBindCurrencyRefusesEther(env e, bytes32 id) {
    bool noEther = ssNoEtherSent(e);

    _ssAMMHook.bindCurrency@withrevert(e, id);
    bool reverted = lastReverted;

    assert(!noEther => reverted, "bindCurrency is not payable");
}

// SS-RV-41: the core's theta read of the stable pool never reverts, and answers readD of its booked reserves.
// NOTE: No state setup: the two reserves, the two scales and the amplification take every value their storage holds.
// UNSAFE: the solve of the stable pool's D is the ssAMMMath model here, which never reverts
rule rvSsTheThetaReadAnswersInEveryState(env e) {
    require(ssNoEtherSent(e), "SCOPE: the zero value call; invariantD is not payable");

    uint256 answer = _ssAMMHook.invariantD@withrevert(e);
    bool reverted = lastReverted;

    assert(!reverted, "no reserve, scale or amplification the storage holds makes the theta read revert");
    assert(answer == readDSsAMMMathCVL(require_uint256(ghostSsReserveZero128 * ghostSsWadScaleZero64),
        require_uint256(ghostSsReserveOne128 * ghostSsWadScaleOne64), require_uint256(ghostSsAmplification64)),
        "the theta read is D of the booked reserves at their frozen scales and the pool's amplification");
}
