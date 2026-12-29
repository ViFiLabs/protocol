// How swaps, deposits, payouts, rent and sweeps move the stable pool's invariant, reserves, shares and rent. Own file: its own definitions.

import "../ssAMMHook_invariants/ssAMMHook_valid_state.spec";
import "../setup/ssAMMHook_solo.spec";
import "../setup/ssAMMHook_high_level_definitions.spec";

// The scene's neighbour models, bound at every setup.
override function setupssAMMHookModels() {
    setupssAMMHookNeighbours();
}

// SS-HL-01: ⭐ a fixed-input swap never lowers the stable pool's invariant.
// NOTE: Both invariants are read in the swap's own order, the input's reserve first.
rule hlSsExactInputSwapNeverLowersTheInvariantInSwapOrder(env e, address sender, PoolIdLibrary.PoolKey key,
    Hooks.SwapParams params, bytes hookData)
{
    setupssAMMHookValidState(e);

    bool zeroForOne = params.zeroForOne;
    mathint scaleIn = zeroForOne ? ghostSsWadScaleZero64 : ghostSsWadScaleOne64;
    mathint scaleOut = zeroForOne ? ghostSsWadScaleOne64 : ghostSsWadScaleZero64;
    mathint invariantBefore = zeroForOne
        ? ssInvariantOf(ghostSsReserveZero128, scaleIn, ghostSsReserveOne128, scaleOut)
        : ssInvariantOf(ghostSsReserveOne128, scaleIn, ghostSsReserveZero128, scaleOut);

    _ssAMMHook.beforeSwap(e, sender, key, params, hookData);

    mathint invariantAfter = zeroForOne
        ? ssInvariantOf(ghostSsReserveZero128, scaleIn, ghostSsReserveOne128, scaleOut)
        : ssInvariantOf(ghostSsReserveOne128, scaleIn, ghostSsReserveZero128, scaleOut);
    assert(params.amountSpecified < 0 => invariantAfter >= invariantBefore,
        "a trade sized by its input leaves the pool's invariant no lower");
}

// SS-HL-02: a fixed-output swap never lowers the stable pool's invariant as the hook checks it.
// NOTE: The invariant is read input first before the swap and output first after it.
rule hlSsExactOutputSwapNeverLowersTheInvariantInTheHooksCheckOrder(env e, address sender,
    PoolIdLibrary.PoolKey key, Hooks.SwapParams params, bytes hookData)
{
    setupssAMMHookValidState(e);

    bool zeroForOne = params.zeroForOne;
    mathint scaleIn = zeroForOne ? ghostSsWadScaleZero64 : ghostSsWadScaleOne64;
    mathint scaleOut = zeroForOne ? ghostSsWadScaleOne64 : ghostSsWadScaleZero64;
    mathint invariantBefore = zeroForOne
        ? ssInvariantOf(ghostSsReserveZero128, scaleIn, ghostSsReserveOne128, scaleOut)
        : ssInvariantOf(ghostSsReserveOne128, scaleIn, ghostSsReserveZero128, scaleOut);

    _ssAMMHook.beforeSwap(e, sender, key, params, hookData);

    mathint invariantAfter = zeroForOne
        ? ssInvariantOf(ghostSsReserveOne128, scaleOut, ghostSsReserveZero128, scaleIn)
        : ssInvariantOf(ghostSsReserveZero128, scaleOut, ghostSsReserveOne128, scaleIn);
    assert(params.amountSpecified > 0 => invariantAfter >= invariantBefore,
        "a trade sized by its output restores the invariant the hook checks");
}

// SS-HL-03: a swap raises the input currency's reserve by exactly the input it charges.
rule hlSsSwapRaisesTheInputReserveByWhatItCharges(env e, address sender, PoolIdLibrary.PoolKey key,
    Hooks.SwapParams params, bytes hookData)
{
    setupssAMMHookValidState(e);

    bool zeroForOne = params.zeroForOne;
    mathint inBefore = zeroForOne ? ghostSsReserveZero128 : ghostSsReserveOne128;

    bytes4 answer;
    BeforeSwapDeltaLibrary.BeforeSwapDelta delta;
    uint24 feeOverride;
    answer, delta, feeOverride = _ssAMMHook.beforeSwap(e, sender, key, params, hookData);
    mathint charged = params.amountSpecified < 0
        ? to_mathint(_HelperCVL.getSpecifiedDelta(delta))
        : to_mathint(_HelperCVL.getUnspecifiedDelta(delta));

    mathint inAfter = zeroForOne ? ghostSsReserveZero128 : ghostSsReserveOne128;
    assert(inAfter - inBefore == charged, "the pool books exactly the input the swapper is charged");
}

// SS-HL-04: a swap lowers the output currency's reserve by exactly the output it pays.
rule hlSsSwapLowersTheOutputReserveByWhatItPays(env e, address sender, PoolIdLibrary.PoolKey key,
    Hooks.SwapParams params, bytes hookData)
{
    setupssAMMHookValidState(e);

    bool zeroForOne = params.zeroForOne;
    mathint outBefore = zeroForOne ? ghostSsReserveOne128 : ghostSsReserveZero128;

    bytes4 answer;
    BeforeSwapDeltaLibrary.BeforeSwapDelta delta;
    uint24 feeOverride;
    answer, delta, feeOverride = _ssAMMHook.beforeSwap(e, sender, key, params, hookData);
    mathint paid = params.amountSpecified < 0
        ? 0 - to_mathint(_HelperCVL.getUnspecifiedDelta(delta))
        : 0 - to_mathint(_HelperCVL.getSpecifiedDelta(delta));

    mathint outAfter = zeroForOne ? ghostSsReserveOne128 : ghostSsReserveZero128;
    assert(outBefore - outAfter == paid, "the pool gives up exactly the output the swapper receives");
}

// SS-HL-05: ⭐ a later deposit mints shares at most in proportion to the invariant's rise.
rule hlSsLaterDepositMintsAtMostItsShareOfTheInvariantRise(env e, BaseCustomAccounting.AddLiquidityParams params) {
    setupssAMMHookValidState(e);

    mathint supplyBefore = SS_SHARE_SUPPLY();
    mathint activeBefore = ghostSsTotalShares256;
    mathint invariantBefore = ssInvariantOf(ghostSsReserveZero128, ghostSsWadScaleZero64, ghostSsReserveOne128,
        ghostSsWadScaleOne64);

    _ssAMMHook.addLiquidity(e, params);

    mathint invariantAfter = ssInvariantOf(ghostSsReserveZero128, ghostSsWadScaleZero64, ghostSsReserveOne128,
        ghostSsWadScaleOne64);
    mathint minted = ghostSsTotalShares256 - activeBefore;
    assert(supplyBefore != 0 => minted * invariantBefore <= supplyBefore * (invariantAfter - invariantBefore),
        "a joiner gets no more of the pool than their deposit adds to it");
}

// SS-HL-06: the first deposit credits its owner the pool's invariant less the locked minimum.
rule hlSsFirstDepositCreditsTheInvariantLessTheLockedRow(env e, address owner,
    BaseCustomAccounting.AddLiquidityParams params)
{
    setupssAMMHookValidState(e);

    mathint supplyBefore = SS_SHARE_SUPPLY();
    mathint ownerBefore = ghostSsShares256[owner];

    _ssAMMHook.addLiquidity(e, params);

    mathint invariantAfter = ssInvariantOf(ghostSsReserveZero128, ghostSsWadScaleZero64, ghostSsReserveOne128,
        ghostSsWadScaleOne64);
    assert(supplyBefore == 0 && params.userInputSalt == to_bytes32(owner)
        => ghostSsShares256[owner] - ownerBefore == invariantAfter - MINIMUM_LIQUIDITY_SS_CVL(),
        "the opening Guarantor holds the whole invariant but the locked row");
}

// SS-HL-07: a payout lowers the stable pool's first reserve by the owner's pending slice, rounded down.
rule hlSsPayoutLowersTheFirstReserveByThePendingSlice(env e, address owner,
    BaseCustomAccounting.RemoveLiquidityParams params)
{
    setupssAMMHookValidState(e);

    mathint supplyBefore = SS_SHARE_SUPPLY();
    mathint pendingBefore = ghostSsPendingShares256[owner];
    mathint reserveBefore = ghostSsReserveZero128;

    _ssAMMHook.removeLiquidity(e, params);

    assert(params.userInputSalt == to_bytes32(owner)
        => reserveBefore - ghostSsReserveZero128 == reserveBefore * pendingBefore / supplyBefore,
        "a payout takes the pending shares' pro rata slice of currency0");
}

// SS-HL-08: a payout lowers the stable pool's second reserve by the owner's pending slice, rounded down.
rule hlSsPayoutLowersTheSecondReserveByThePendingSlice(env e, address owner,
    BaseCustomAccounting.RemoveLiquidityParams params)
{
    setupssAMMHookValidState(e);

    mathint supplyBefore = SS_SHARE_SUPPLY();
    mathint pendingBefore = ghostSsPendingShares256[owner];
    mathint reserveBefore = ghostSsReserveOne128;

    _ssAMMHook.removeLiquidity(e, params);

    assert(params.userInputSalt == to_bytes32(owner)
        => reserveBefore - ghostSsReserveOne128 == reserveBefore * pendingBefore / supplyBefore,
        "a payout takes the pending shares' pro rata slice of currency1");
}

// SS-HL-09: closing an owner's book lowers the first reserve by their whole share, rounded down.
rule hlSsBookClosureLowersTheFirstReserveByTheOwnersSlice(env e, address owner) {
    setupssAMMHookValidState(e);

    mathint supplyBefore = SS_SHARE_SUPPLY();
    mathint heldBefore = ghostSsShares256[owner] + ghostSsPendingShares256[owner];
    mathint reserveBefore = ghostSsReserveZero128;

    _ssAMMHook.claimBook(e, owner);

    assert(reserveBefore - ghostSsReserveZero128 == reserveBefore * heldBefore / supplyBefore,
        "a closed book takes its pro rata slice of currency0 and no more");
}

// SS-HL-10: closing an owner's book lowers the second reserve by their whole share, rounded down.
rule hlSsBookClosureLowersTheSecondReserveByTheOwnersSlice(env e, address owner) {
    setupssAMMHookValidState(e);

    mathint supplyBefore = SS_SHARE_SUPPLY();
    mathint heldBefore = ghostSsShares256[owner] + ghostSsPendingShares256[owner];
    mathint reserveBefore = ghostSsReserveOne128;

    _ssAMMHook.claimBook(e, owner);

    assert(reserveBefore - ghostSsReserveOne128 == reserveBefore * heldBefore / supplyBefore,
        "a closed book takes its pro rata slice of currency1 and no more");
}

// SS-HL-11: a withdrawal request banks the rent the owner's active shares have earned so far.
rule hlSsWithdrawalRequestBanksTheRentEarnedSoFar(env e, address owner, uint256 sharesOut) {
    setupssAMMHookValidState(e);

    mathint index = ghostMvCvlRentIndex256[ghostSsCurrencyId];
    mathint bankedBefore = ghostSsRentPendingOf256[owner];
    mathint earned = ssEarnedSince(owner, index);

    _ssAMMHook.requestRemoveLiquidity(e, owner, sharesOut);

    assert(ghostSsRentPendingOf256[owner] == bankedBefore + earned,
        "shares leaving the active base keep the rent they already earned");
}

// SS-HL-12: settling rent splits the owed rent exactly into USDC paid and rent kept banked.
rule hlSsSettleRentSplitsWhatIsOwedWithoutLoss(env e, address holder) {
    setupssAMMHookValidState(e);

    mathint index = ghostMvCvlRentIndex256[ghostSsCurrencyId];
    mathint owedBefore = ghostSsRentPendingOf256[holder] + ssEarnedSince(holder, index);

    uint256 owed = _ssAMMHook.settleRent(e, holder);

    assert(owed * USDC_TO_WAD_SS_CVL() + ghostSsRentPendingOf256[holder] == owedBefore,
        "settling rent neither loses nor invents a wei of what is owed");
}

// SS-HL-13: a sweep leaves the stable pool's first reserve untouched while any Guarantor share remains.
rule hlSsSweepKeepsTheFirstReserveWhileAGuarantorShareRemains(env e, address to0, address to1) {
    setupssAMMHookValidState(e);

    bool guarantorRemains = ghostSsTotalPending256 != 0 || ghostSsTotalShares256 != MINIMUM_LIQUIDITY_SS_CVL();
    mathint reserveBefore = ghostSsReserveZero128;

    _ssAMMHook.sweep(e, to0, to1);

    assert(guarantorRemains => ghostSsReserveZero128 == reserveBefore,
        "a sweep takes no currency0 a Guarantor still owns");
}

// SS-HL-14: a sweep leaves the stable pool's second reserve untouched while any Guarantor share remains.
rule hlSsSweepKeepsTheSecondReserveWhileAGuarantorShareRemains(env e, address to0, address to1) {
    setupssAMMHookValidState(e);

    bool guarantorRemains = ghostSsTotalPending256 != 0 || ghostSsTotalShares256 != MINIMUM_LIQUIDITY_SS_CVL();
    mathint reserveBefore = ghostSsReserveOne128;

    _ssAMMHook.sweep(e, to0, to1);

    assert(guarantorRemains => ghostSsReserveOne128 == reserveBefore,
        "a sweep takes no currency1 a Guarantor still owns");
}

// SS-HL-15: after a sweep, the pool's claims on its first currency equal its reserve plus escrow.
rule hlSsSweepLeavesNoFirstCurrencyClaimAboveTheReserve(env e, address to0, address to1) {
    setupssAMMHookValidState(e);

    address poolManager = _ssAMMHook.poolManager();
    uint256 claimId = require_uint256(to_mathint(ghostSsPoolKeyCurrencyZero));

    _ssAMMHook.sweep(e, to0, to1);

    assert(ghostERC6909Balances128[poolManager][_ssAMMHook][claimId]
        == ghostSsReserveZero128 + ghostSsEscrowTotalZero128,
        "a sweep pays out every currency0 claim no reserve or escrowed leg stands behind");
}

// SS-HL-16: after a sweep, the pool's claims on its second currency equal its reserve plus escrow.
rule hlSsSweepLeavesNoSecondCurrencyClaimAboveTheReserve(env e, address to0, address to1) {
    setupssAMMHookValidState(e);

    address poolManager = _ssAMMHook.poolManager();
    uint256 claimId = require_uint256(to_mathint(ghostSsPoolKeyCurrencyOne));

    _ssAMMHook.sweep(e, to0, to1);

    assert(ghostERC6909Balances128[poolManager][_ssAMMHook][claimId]
        == ghostSsReserveOne128 + ghostSsEscrowTotalOne128,
        "a sweep pays out every currency1 claim no reserve or escrowed leg stands behind");
}

// SS-HL-17: a sweep empties the pool's share supply once only the locked minimum is left.
rule hlSsSweepResetsThePoolOnceOnlyTheLockedRowRemains(env e, address to0, address to1) {
    setupssAMMHookValidState(e);

    bool onlyTheLockedRow = ghostSsTotalPending256 == 0 && ghostSsTotalShares256 == MINIMUM_LIQUIDITY_SS_CVL();

    _ssAMMHook.sweep(e, to0, to1);

    assert(onlyTheLockedRow => ghostSsTotalShares256 == 0, "an abandoned pool resets so the next deposit opens it");
}

// SS-HL-27: settling a holder's rent leaves less than one USDC unit banked with the stable pool.
rule hlSsSettleRentLeavesLessThanOneUsdcUnitBanked(env e, address holder) {
    setupssAMMHookValidState(e);

    _ssAMMHook.settleRent(e, holder);

    assert(ghostSsRentPendingOf256[holder] < USDC_TO_WAD_SS_CVL(), "a settlement pays every whole USDC unit owed");
}

// SS-HL-28: a deposit-withdrawal round trip repays at most the first currency paid, unless it leaned second.
// NOTE: Proved per call in realistic blocks, the round trip by chaining their states, the chain checked by script.
rule hlSsRoundTripNotLeaningAwayReturnsAtMostTheFirstCurrencyPaidIn(env eAdd, env eAsk, env eExit, address owner,
    BaseCustomAccounting.AddLiquidityParams addParams, BaseCustomAccounting.RemoveLiquidityParams exitParams)
{
    setupssAMMHookValidState(eAdd);

    bool ownBook = addParams.userInputSalt == to_bytes32(owner) && exitParams.userInputSalt == to_bytes32(owner);
    mathint supplyBefore = SS_SHARE_SUPPLY();
    mathint pendingBefore = ghostSsPendingShares256[owner];
    mathint sharesBefore = ghostSsShares256[owner];
    mathint reserveBefore = ghostSsReserveZero128;
    mathint invariantBefore = ssInvariantOf(ghostSsReserveZero128, ghostSsWadScaleZero64, ghostSsReserveOne128,
        ghostSsWadScaleOne64);

    _ssAMMHook.addLiquidity(eAdd, addParams);

    mathint minted = ghostSsShares256[owner] - sharesBefore;
    mathint paidIn = ghostSsReserveZero128 - reserveBefore;
    mathint invariantAfter = ssInvariantOf(ghostSsReserveZero128, ghostSsWadScaleZero64, ghostSsReserveOne128,
        ghostSsWadScaleOne64);

    _ssAMMHook.requestRemoveLiquidity(eAsk, owner, require_uint256(minted));

    mathint reserveBeforeExit = ghostSsReserveZero128;

    _ssAMMHook.removeLiquidity(eExit, exitParams);

    mathint paidOut = reserveBeforeExit - ghostSsReserveZero128;
    bool leanedSecond = (invariantAfter - invariantBefore) * reserveBefore > invariantBefore * paidIn;

    assert(ownBook && supplyBefore != 0 && pendingBefore == 0 && !leanedSecond => paidOut <= paidIn,
        "a round trip pays back no more currency0 than it paid in");
}

// SS-HL-29: a deposit-withdrawal round trip repays at most the second currency paid, unless it leaned first.
// NOTE: Proved per call in realistic blocks, the round trip by chaining their states, the chain checked by script.
rule hlSsRoundTripNotLeaningAwayReturnsAtMostTheSecondCurrencyPaidIn(env eAdd, env eAsk, env eExit, address owner,
    BaseCustomAccounting.AddLiquidityParams addParams, BaseCustomAccounting.RemoveLiquidityParams exitParams)
{
    setupssAMMHookValidState(eAdd);

    bool ownBook = addParams.userInputSalt == to_bytes32(owner) && exitParams.userInputSalt == to_bytes32(owner);
    mathint supplyBefore = SS_SHARE_SUPPLY();
    mathint pendingBefore = ghostSsPendingShares256[owner];
    mathint sharesBefore = ghostSsShares256[owner];
    mathint reserveBefore = ghostSsReserveOne128;
    mathint invariantBefore = ssInvariantOf(ghostSsReserveZero128, ghostSsWadScaleZero64, ghostSsReserveOne128,
        ghostSsWadScaleOne64);

    _ssAMMHook.addLiquidity(eAdd, addParams);

    mathint minted = ghostSsShares256[owner] - sharesBefore;
    mathint paidIn = ghostSsReserveOne128 - reserveBefore;
    mathint invariantAfter = ssInvariantOf(ghostSsReserveZero128, ghostSsWadScaleZero64, ghostSsReserveOne128,
        ghostSsWadScaleOne64);

    _ssAMMHook.requestRemoveLiquidity(eAsk, owner, require_uint256(minted));

    mathint reserveBeforeExit = ghostSsReserveOne128;

    _ssAMMHook.removeLiquidity(eExit, exitParams);

    mathint paidOut = reserveBeforeExit - ghostSsReserveOne128;
    bool leanedFirst = (invariantAfter - invariantBefore) * reserveBefore > invariantBefore * paidIn;

    assert(ownBook && supplyBefore != 0 && pendingBefore == 0 && !leanedFirst => paidOut <= paidIn,
        "a round trip pays back no more currency1 than it paid in");
}

// SS-HL-30: of pool calls, only deposits and sweeps move the protocol's tokens absent shares and escrow.
// SCOPE: a core holding a share row or an escrowed leg of its own is not covered.
rule hlSsCoreBalanceMovesOnlyByDepositOrSweep(env e, method f, calldataarg args, address token)
filtered { f -> !EXCLUDED_FUNCTION_SS(f) } {
    setupssAMMHookValidState(e);

    bool coreOwnsNoShares = ghostSsShares256[ghostSsCore] == 0 && ghostSsPendingShares256[ghostSsCore] == 0
        && ghostSsEscrowZeroOf256[ghostSsCore] == 0 && ghostSsEscrowOneOf256[ghostSsCore] == 0;
    mathint balanceBefore = ghostERC20Balances128[token][ghostSsCore];

    f(e, args);

    assert(coreOwnsNoShares && ghostERC20Balances128[token][ghostSsCore] != balanceBefore
        => f.selector == sig:addLiquidity(BaseCustomAccounting.AddLiquidityParams).selector
            || f.selector == sig:sweep(address, address).selector,
        "the core's tokens move through the hook only on a deposit or a sweep");
}

// SS-HL-31: a later deposit mints no fewer shares than the invariant's rise gives, rounded down.
rule hlSsLaterDepositMintsTheWholeSupplysShareOfTheRise(env e, BaseCustomAccounting.AddLiquidityParams params) {
    setupssAMMHookValidState(e);

    mathint supplyBefore = SS_SHARE_SUPPLY();
    mathint activeBefore = ghostSsTotalShares256;
    mathint invariantBefore = ssInvariantOf(ghostSsReserveZero128, ghostSsWadScaleZero64, ghostSsReserveOne128,
        ghostSsWadScaleOne64);

    _ssAMMHook.addLiquidity(e, params);

    mathint invariantAfter = ssInvariantOf(ghostSsReserveZero128, ghostSsWadScaleZero64, ghostSsReserveOne128,
        ghostSsWadScaleOne64);
    mathint minted = ghostSsTotalShares256 - activeBefore;
    assert(supplyBefore != 0 => (minted + 1) * invariantBefore > supplyBefore * (invariantAfter - invariantBefore),
        "a joiner gets no less than its share of the rise, rounded down");
}

// SS-HL-32: with 18-decimal tokens, paying swaps end at the solved or first reserve restoring the invariant.
rule hlSsSwapSettlesWhereTheInvariantIsFirstRestored(env e, address sender, PoolIdLibrary.PoolKey key,
    Hooks.SwapParams params, bytes hookData)
{
    setupssAMMHookValidState(e);
    require(ghostSsWadScaleZero64 == 1 && ghostSsWadScaleOne64 == 1,
        "SCOPE: two 18-decimal legs, where each reserve is its own WAD value and no rounding hides a wei");

    bool zeroForOne = params.zeroForOne;
    bool exactInput = params.amountSpecified < 0;
    mathint inBefore = zeroForOne ? ghostSsReserveZero128 : ghostSsReserveOne128;
    mathint outBefore = zeroForOne ? ghostSsReserveOne128 : ghostSsReserveZero128;
    uint256 a = _ssAMMHook.amplification();
    uint256 dBefore = ghostSsAMMMathD(require_uint256(inBefore), require_uint256(outBefore), a);

    _ssAMMHook.beforeSwap(e, sender, key, params, hookData);

    mathint inAfter = zeroForOne ? ghostSsReserveZero128 : ghostSsReserveOne128;
    mathint outAfter = zeroForOne ? ghostSsReserveOne128 : ghostSsReserveZero128;
    uint256 known = require_uint256(exactInput ? inAfter : outAfter);
    mathint solved = exactInput ? outAfter : inAfter;
    uint256 weiLess = require_uint256(solved - 1);
    bool paysOut = !exactInput || outAfter < outBefore;
    assert(paysOut => solved == ghostSsAMMMathY(known, dBefore, a) || ghostSsAMMMathD(known, weiLess, a) < dBefore,
        "a swap settles where the curve first restores the invariant");
}
