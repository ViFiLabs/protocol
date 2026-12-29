// Setters store what they are given; fee switch, valuation requests, equity at zero, donations leave prices. Own file: by topic only.

import "../VifiUSDC_state/VifiUSDC_valid_state.spec";
import "../setup/core/VifiUSDC_solo.spec";
import "../setup/core/VifiUSDC_senior_claims_width.spec";

// The scene's neighbour models, bound at every setup.
override function setupVifiUSDCModels() {
    setupVifiUSDCNeighbours();
}

// The keeper's mark moves the core's marks, which the core model redraws.
override function onMarkVifiKeeperCVL(env e) {
    mvMarkYieldEffectCVL();
}

// VU-HL-57: switching the performance fee on lifts the high water mark to a higher share price.
rule hlVuSwitchingThePerformanceFeeOnLiftsTheHighWaterMark(env e, uint16 entry, uint16 exit, uint16 mgmt,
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

// VU-HL-58: a fee change stores the four rates it is given.
rule hlVuFeeChangeStoresItsFourRates(env e, uint16 entry, uint16 exit, uint16 mgmt, uint16 perf) {
    setupVifiUSDCValidState(e);

    setFees(e, entry, exit, mgmt, perf);

    assert(ghostVuEntryFeeBps16 == to_mathint(entry) && ghostVuExitFeeBps16 == to_mathint(exit)
        && ghostVuMgmtFeeBps16 == to_mathint(mgmt) && ghostVuPerfFeeBps16 == to_mathint(perf),
        "the vault charges the entry, exit, management and performance rates it was given");
}

// VU-HL-59: a retiming stores the cooldown and the epoch length it is given.
rule hlVuRetimingStoresItsCooldownAndEpochLength(env e, uint64 cooldown, uint64 epochLength) {
    setupVifiUSDCValidState(e);

    setEpochTiming(e, cooldown, epochLength);

    assert(ghostVuCooldown64 == to_mathint(cooldown) && ghostVuEpochLength64 == to_mathint(epochLength),
        "the next epochs open with the cooldown and the length the retiming gave");
}

// VU-HL-60: setting an operator records the caller's approval of it as given.
rule hlVuSetOperatorRecordsTheCallersApproval(env e, address operator, bool approved) {
    setupVifiUSDCValidState(e);

    bool done = setOperator(e, operator, approved);

    assert(done && ghostVuOperators[e.msg.sender][operator] == approved,
        "the caller's operator holds the approval the caller gave, a revocation included");
}

// VU-HL-61: each deposit, mint or epoch pricing requests exactly one valuation update.
rule hlVuAPricingDoorMarksTheBookOnce(env e, method f, calldataarg args)
filtered {
    f -> f.selector == sig:deposit(uint256, address).selector || f.selector == sig:mint(uint256, address).selector
        || f.selector == sig:fulfillEpoch().selector
} {
    setupVifiUSDCValidState(e);

    f(e, args);

    assert(ghostVifiKeeperMarkCalls == 1, "a pricing function asks the keeper for exactly one mark");
}

// VU-HL-62: the holders' equity reads zero once debts and fees reach the vault's net asset value.
// NOTE: Core views read as answering outside core calls and within model widths.
rule hlVuLiveNavReadsZeroOnceTheSeniorClaimsReachTheNav(env e) {
    setupVifiUSDCValidState(e);

    mathint booked = MV_CVL_NAV_WAD();
    mathint senior = (ghostVuOutstandingObligation256 + ghostVuPendingFees256) * USDC_TO_WAD_VU_CVL();
    require(VU_SENIOR_CLAIMS_FIT_WIDENED_TO_WAD(),
        "UNSAFE: the unpaid obligations plus pending fees, widened to WAD, fit 256 bits");

    mathint holdersNav = liveNav@withrevert(e);
    bool reverted = lastReverted;

    assert(!reverted && (senior >= booked => holdersNav == 0),
        "the holders' NAV answers, and is zero once the senior claims take it");
}

// VU-HL-63: shares sent straight to the vault leave the share price as it was.
rule hlVuSharesSentToTheVaultLeaveTheSharePrice(env e, uint256 shares) {
    setupVifiUSDCValidState(e);

    mathint priceBefore = sharePrice(e);

    transfer(e, _VifiUSDC, shares);

    mathint priceAfter = sharePrice(e);

    assert(priceAfter == priceBefore, "shares given to the vault price no holder higher or lower");
}

// VU-HL-64: USDC sent straight to the vault leaves the holders' net asset value as it was.
rule hlVuUsdcSentToTheVaultLeavesTheHoldersNav(env e, address holder, uint256 amount) {
    setupVifiUSDCValidState(e);
    address usdc = _VifiUSDC.asset();

    mathint navBefore = liveNav(e);

    safeTransferERC20CVL(usdc, holder, _VifiUSDC, amount);

    mathint navAfter = liveNav(e);

    assert(navAfter == navBefore, "USDC given to the vault moves no holder's NAV");
}

// VU-HL-77: the asset conversion never counts the unpaid obligations or the pending fees.
rule hlVuConvertToAssetsLeavesOutTheSeniorClaims(env e, uint256 shares) {
    setupVifiUSDCValidState(e);

    mathint booked = MV_CVL_NAV_WAD();
    mathint senior = (ghostVuOutstandingObligation256 + ghostVuPendingFees256) * USDC_TO_WAD_VU_CVL();
    mathint netted = booked > senior ? booked - senior : 0;
    mathint supply = ghostERC20TotalSupply256[_VifiUSDC];

    mathint assets = convertToAssets(e, shares);

    assert(assets * USDC_TO_WAD_VU_CVL() * (supply + 10^DECIMALS_OFFSET_VU_CVL())
        <= shares * (netted + USDC_TO_WAD_VU_CVL()),
        "senior claims never inflate the assets a share converts to");
}

// VU-HL-76: the share conversion prices at NAV less debts and pending fees, rounded down.
rule hlVuConvertToSharesPricesTheNettedNav(env e, uint256 assets) {
    setupVifiUSDCValidState(e);

    mathint booked = MV_CVL_NAV_WAD();
    mathint senior = (ghostVuOutstandingObligation256 + ghostVuPendingFees256) * USDC_TO_WAD_VU_CVL();
    mathint netted = booked > senior ? booked - senior : 0;
    mathint supply = ghostERC20TotalSupply256[_VifiUSDC];
    mathint worth = assets * USDC_TO_WAD_VU_CVL() * (supply + 10^DECIMALS_OFFSET_VU_CVL());
    mathint unit = netted + USDC_TO_WAD_VU_CVL();

    mathint shares = convertToShares(e, assets);

    assert(shares * unit <= worth && worth < (shares + 1) * unit,
        "the share conversion prices the netted nav, rounded down");
}

// VU-HL-78: ⭐ a deposit never mints more shares than its assets less a rounded-down fee buy.
rule hlVuADepositNeverMintsMoreThanItsNetAssetsBuy(env e, uint256 assets, address receiver) {
    setupVifiUSDCValidState(e);

    mathint netWad = (assets - assets * ghostVuEntryFeeBps16 / BPS_VU_CVL()) * USDC_TO_WAD_VU_CVL();

    mathint shares = deposit(e, assets, receiver);

    mathint navAfter = liveNav(e);
    mathint supplyAfter = ghostERC20TotalSupply256[_VifiUSDC];

    assert(shares * (navAfter - netWad + USDC_TO_WAD_VU_CVL())
        <= netWad * (supplyAfter - shares + 10^DECIMALS_OFFSET_VU_CVL()),
        "the shares minted never pass what the net USDC buys");
}

// VU-HL-65: with no shares or net assets, each smallest USDC unit converts to 10^12 share units.
rule hlVuAnEmptyVaultCountsATrillionShareUnitsPerRawUnit(env e, uint256 assets) {
    setupVifiUSDCValidState(e);

    bool empty = ghostERC20TotalSupply256[_VifiUSDC] == 0;
    mathint holdersNav = liveNav(e);

    mathint shares = convertToShares(e, assets);

    assert(empty && holdersNav == 0 => shares == assets * 1000000000000,
        "an empty vault prices one raw unit at 1e12 share units");
}

// VU-HL-66: a deposit into an empty vault never leaves the price above the high water mark.
rule hlVuAFirstDepositLeavesTheSharePriceAtMostTheMark(env e, uint256 assets, address receiver) {
    setupVifiUSDCValidState(e);

    bool empty = ghostERC20TotalSupply256[_VifiUSDC] == 0;

    deposit(e, assets, receiver);

    mathint price = sharePrice(e);

    assert(empty => price <= ghostVuHighWaterMark256, "a first deposit leaves the share price at or under the mark");
}

// VU-HL-71: a mint into an empty vault never leaves the price above the high water mark.
rule hlVuAFirstMintLeavesTheSharePriceAtMostTheMark(env e, uint256 shares, address receiver) {
    setupVifiUSDCValidState(e);

    bool empty = ghostERC20TotalSupply256[_VifiUSDC] == 0;

    mint(e, shares, receiver);

    mathint price = sharePrice(e);

    assert(empty => price <= ghostVuHighWaterMark256, "a first mint leaves the share price at or under the mark");
}

// VU-HL-72: once priced, a payable request shows pending shares until its epoch is fully funded.
rule hlVuAPayableRequestPendsUntilItsEpochIsFullyFunded(env e, uint64 ep, address c) {
    setupVifiUSDCValidState(e);

    bool priced = ep != 0 && ghostVuEpochFulfilled[ep];
    uint256 remaining = require_uint256(ghostVuRequested256[ep][c] - ghostVuClaimed256[ep][c]);
    bool payable = remaining != 0 && settlementAssetsExt(e, ep, remaining) != 0;

    uint256 pending = pendingRedeemRequest(e, ep, c);

    assert(priced && payable && pending == 0 => ghostVuEpochPaid256[ep] == ghostVuEpochObligation256[ep],
        "no payable request reads zero pending while its epoch is still short");
}

// VU-HL-89: a redemption request returns as its id the epoch its shares joined, never epoch zero.
rule hlVuARequestReturnsTheEpochItJoinedAsItsId(env e, uint256 shares, address controller, address owner) {
    setupVifiUSDCValidState(e);

    uint256 requestId = requestRedeem(e, shares, controller, owner);

    assert(to_mathint(requestId) == to_mathint(ghostVuEpochIndex64) && requestId != 0,
        "a request's id is the open epoch its shares joined, never zero");
}

// VU-HL-73: once priced, a payable request's pending, claimable and claimed shares add up to its total.
rule hlVuTheRequestViewsAddUpToTheRequest(env e, uint64 ep, address c) {
    setupVifiUSDCValidState(e);

    bool priced = ep != 0 && ghostVuEpochFulfilled[ep];
    uint256 remaining = require_uint256(ghostVuRequested256[ep][c] - ghostVuClaimed256[ep][c]);
    bool payable = remaining != 0 && settlementAssetsExt(e, ep, remaining) != 0;

    mathint pending = pendingRedeemRequest(e, ep, c);
    mathint claimable = claimableRedeemRequest(e, ep, c);

    assert(priced && payable => pending + claimable + ghostVuClaimed256[ep][c] == ghostVuRequested256[ep][c],
        "a payable request's views and claims add up to the shares it asked");
}

// VU-HL-70: the share price never counts the unpaid obligations or the pending fees.
rule hlVuSharePriceLeavesOutTheSeniorClaims(env e) {
    setupVifiUSDCValidState(e);

    mathint booked = MV_CVL_NAV_WAD();
    mathint senior = (ghostVuOutstandingObligation256 + ghostVuPendingFees256) * USDC_TO_WAD_VU_CVL();
    mathint netted = booked > senior ? booked - senior : 0;
    mathint supply = ghostERC20TotalSupply256[_VifiUSDC];

    mathint price = sharePrice(e);

    assert(price * (supply + 10^DECIMALS_OFFSET_VU_CVL()) <= (netted + USDC_TO_WAD_VU_CVL()) * WAD_VU_CVL(),
        "senior claims never lift the price a holder's share reads");
}

// VU-HL-69: the total assets never count the unpaid obligations or the pending fees.
rule hlVuTotalAssetsLeaveOutTheSeniorClaims(env e) {
    setupVifiUSDCValidState(e);

    mathint booked = MV_CVL_NAV_WAD();
    mathint senior = (ghostVuOutstandingObligation256 + ghostVuPendingFees256) * USDC_TO_WAD_VU_CVL();
    mathint netted = booked > senior ? booked - senior : 0;

    mathint total = totalAssets(e);

    assert(total * USDC_TO_WAD_VU_CVL() <= netted,
        "senior claims never lift the vault's reported total assets");
}

// VU-HL-75: a withdrawal records exactly the USDC requested as paid out of its epoch.
rule hlVuAWithdrawalBooksExactlyTheUsdcAskedFor(env e, uint256 assets, address receiver, address controller) {
    setupVifiUSDCValidState(e);

    uint64 ep;
    bool found;
    ep, found = peekHeadExt(e, controller);
    mathint deliveredBefore = ghostVuEpochDelivered256[ep];

    withdraw(e, assets, receiver, controller);

    assert(found => ghostVuEpochDelivered256[ep] == deliveredBefore + assets,
        "a withdrawal books exactly the USDC it asks for");
}

// VU-HL-74: a withdrawal discharges at least the shares its USDC is worth at its epoch's rate.
rule hlVuAWithdrawalDischargesAtLeastTheSharesItsUsdcIsWorth(env e, uint256 assets, address receiver,
    address controller) {
    setupVifiUSDCValidState(e);

    uint64 ep;
    bool found;
    ep, found = peekHeadExt(e, controller);
    mathint obligation = ghostVuEpochObligation256[ep];
    mathint batch = ghostVuEpochSharesRequested256[ep];

    mathint shares = withdraw(e, assets, receiver, controller);

    assert(found => shares * obligation >= assets * batch,
        "the claimant gives up every share its withdrawn USDC is worth");
}
