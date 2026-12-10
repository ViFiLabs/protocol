// Setters store what they are given; fee switch, valuation requests, equity at zero, donations leave prices. Own file: by topic only.

import "../VifiUSDC_state/VifiUSDC_valid_state.spec";
import "../setup/core/VifiUSDC_solo.spec";

// The scene's neighbour models, bound at every setup.
override function setupVifiUSDCModels() {
    setupVifiUSDCNeighbours();
}

// The keeper's mark moves the core's marks, which the core model redraws.
override function onMarkVifiKeeperCVL(env e) {
    mvMarkYieldEffectCVL();
}

// VU-UT-02: switching the performance fee on lifts the high water mark to the share price, if that is higher.
rule utVuSwitchingThePerformanceFeeOnLiftsTheHighWaterMark(env e, uint16 entry, uint16 exit, uint16 mgmt,
    uint16 perf)
{
    setupVifiUSDCValidState(e);
    require(ghostVuPerfFeeBps16 == 0 && perf != 0, "SCOPE: the switch-on, no performance fee in force and one set");

    mathint markBefore = ghostVuHighWaterMark256;

    setFees(e, entry, exit, mgmt, perf);

    // The fee booking and the epoch funding after the lift move neither the NAV net of claims nor the supply.
    mathint price = sharePrice(e);

    assert(ghostVuHighWaterMark256 == (price > markBefore ? price : markBefore),
        "the mark starts the performance fee at the price it is switched on at, never below the old mark");
}

// VU-UT-03: a fee change stores the four rates it is given.
rule utVuFeeChangeStoresItsFourRates(env e, uint16 entry, uint16 exit, uint16 mgmt, uint16 perf) {
    setupVifiUSDCValidState(e);

    setFees(e, entry, exit, mgmt, perf);

    assert(ghostVuEntryFeeBps16 == to_mathint(entry) && ghostVuExitFeeBps16 == to_mathint(exit)
        && ghostVuMgmtFeeBps16 == to_mathint(mgmt) && ghostVuPerfFeeBps16 == to_mathint(perf),
        "the vault charges the entry, exit, management and performance rates it was given");
}

// VU-UT-04: a retiming stores the cooldown and the epoch length it is given.
rule utVuRetimingStoresItsCooldownAndEpochLength(env e, uint64 cooldown, uint64 epochLength) {
    setupVifiUSDCValidState(e);

    setEpochTiming(e, cooldown, epochLength);

    assert(ghostVuCooldown64 == to_mathint(cooldown) && ghostVuEpochLength64 == to_mathint(epochLength),
        "the next epochs open with the cooldown and the length the retiming gave");
}

// VU-UT-05: setting an operator records the caller's approval of it as given.
rule utVuSetOperatorRecordsTheCallersApproval(env e, address operator, bool approved) {
    setupVifiUSDCValidState(e);

    bool done = setOperator(e, operator, approved);

    assert(done && ghostVuOperators[e.msg.sender][operator] == approved,
        "the caller's operator holds the approval the caller gave, a revocation included");
}

// VU-UT-06: each deposit, mint or epoch pricing requests exactly one valuation update.
rule utVuAPricingDoorMarksTheBookOnce(env e, method f, calldataarg args)
filtered {
    f -> f.selector == sig:deposit(uint256, address).selector || f.selector == sig:mint(uint256, address).selector
        || f.selector == sig:fulfillEpoch().selector
} {
    setupVifiUSDCValidState(e);

    f(e, args);

    assert(ghostVifiKeeperMarkCalls == 1, "a pricing function asks the keeper for exactly one mark");
}

// VU-UT-07: the holders' equity reads zero once debts and fees reach the vault's net asset value.
// NOTE: Core views read as answering outside core calls and within model widths.
rule utVuLiveNavReadsZeroOnceTheSeniorClaimsReachTheNav(env e) {
    setupVifiUSDCValidState(e);

    mathint booked = MV_CVL_NAV_WAD();
    mathint senior = (ghostVuOutstandingObligation256 + ghostVuPendingFees256) * USDC_TO_WAD_VU_CVL();
    require(senior <= max_uint256, "UNSAFE: the unpaid obligations plus pending fees, widened to WAD, fit 256 bits");

    mathint holdersNav = liveNav@withrevert(e);
    bool reverted = lastReverted;

    assert(!reverted && (senior >= booked => holdersNav == 0),
        "the holders' NAV answers, and is zero once the senior claims take it");
}

// VU-UT-08: shares sent straight to the vault leave the share price as it was.
rule utVuSharesSentToTheVaultLeaveTheSharePrice(env e, uint256 shares) {
    setupVifiUSDCValidState(e);

    mathint priceBefore = sharePrice(e);

    transfer(e, _VifiUSDC, shares);

    mathint priceAfter = sharePrice(e);

    assert(priceAfter == priceBefore, "shares given to the vault price no holder higher or lower");
}

// VU-UT-09: USDC sent straight to the vault leaves the holders' net asset value as it was.
rule utVuUsdcSentToTheVaultLeavesTheHoldersNav(env e, address holder, uint256 amount) {
    setupVifiUSDCValidState(e);
    address usdc = _VifiUSDC.asset();

    mathint navBefore = liveNav(e);

    safeTransferERC20CVL(usdc, holder, _VifiUSDC, amount);

    mathint navAfter = liveNav(e);

    assert(navAfter == navBefore, "USDC given to the vault moves no holder's NAV");
}
