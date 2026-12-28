// What a yield mark does to the watermarks, and how a payout is funded. Own file: by topic only; others import it.

import "../../shared/env.spec";
import "../../shared/math.spec";
import "../../ayc/BaseAYCAdapter/setup/BaseAYCAdapter_cvl.spec";
import "../setup/venues/MetaVifi_venue_slice_definitions.spec";

// The gas the call holds: every gasleft() read of one call answers it, so fund's floor is a condition named before
// the call (MV_GAS_COVERS_BOTH_ASKS).
ghost mathint ghostMvGasLeft;

hook GAS uint256 g {
    require(to_mathint(g) == ghostMvGasLeft,
        "UNSAFE: gasleft() reads answer one value, so the second ask reads the gas before the first venue's calls");
}

// --- high_level ---

// MV-HL-155: a mark keeps a silent venue's watermark unless its principal reads zero.
rule hlMvTheMarkKeepsASilentVenuesWatermark(env e, uint256 aU, uint256 tU) {
    setupMvVenueSlice(e);

    bool twoStandIns = mvVenueSliceListsTheTwoStandIns();
    uint256 stateA = _AycVenueA.stateCount();
    bool firstSilent = _AycVenueA.refusesValuationAt(stateA) || _AycVenueA.refusesPriceUpdatedAtAt(stateA);
    bool firstNotEmpty = _AycVenueA.refusesPrincipalAt(stateA) || _AycVenueA.principalAt(stateA) != 0;
    uint256 watermarkBefore = _WaterfallMark.watermarkOf(_AycVenueA);

    uint256 y;
    uint256 newAU;
    uint256 shortfall;
    y, newAU, shortfall = _WaterfallMark.markYield(e, aU, tU);

    uint256 watermarkAfter = _WaterfallMark.watermarkOf(_AycVenueA);

    // UNSAFE: the registry lists the two stand-ins, a single venue is cut
    assert(twoStandIns && firstSilent && firstNotEmpty => watermarkAfter == watermarkBefore,
        "a mark keeps a silent venue at its watermark");
}

// MV-HL-155b: a mark leaves a silent zero-principal venue's watermark no higher than the loss left unmet.
// NOTE: The empty-venue case of AycLib: such a venue counts at zero, so the mark books its fall.
// UNSAFE: only the first of the two listed venues is checked; we lose the second
rule hlMvTheMarkWritesAnEmptySilentVenueDownToTheUnmetLoss(env e, uint256 aU, uint256 tU) {
    setupMvVenueSlice(e);

    bool twoStandIns = mvVenueSliceListsTheTwoStandIns();
    uint256 stateA = _AycVenueA.stateCount();
    bool firstSilent = _AycVenueA.refusesValuationAt(stateA) || _AycVenueA.refusesPriceUpdatedAtAt(stateA);
    bool firstEmpty = !_AycVenueA.refusesPrincipalAt(stateA) && _AycVenueA.principalAt(stateA) == 0;

    uint256 y;
    uint256 newAU;
    uint256 shortfall;
    y, newAU, shortfall = _WaterfallMark.markYield(e, aU, tU);

    uint256 watermarkAfter = _WaterfallMark.watermarkOf(_AycVenueA);

    // UNSAFE: the registry lists the two stand-ins, a single venue is cut
    assert(twoStandIns && firstSilent && firstEmpty => watermarkAfter <= shortfall,
        "a mark writes an empty silent venue down to the loss left unmet");
}

// MV-HL-156: with distinct currencies, a mark raises a watermark no higher than the value it read.
// NOTE: Proved per venue step (gain step at loop bound 2), the whole mark by the loop's structure, checked by script.
// PROVED: hlMvTheLossStepNeverRaisesAWatermark, hlMvTheGainStepRaisesAWatermarkNoHigherThanTheValueRead, hlMvTheLossStepLeavesEveryOtherWatermark, hlMvTheGainStepLeavesEveryOtherWatermark
// UNSAFE: only the first of the two listed venues is checked; we lose the second
rule hlMvTheMarkRaisesAWatermarkNoHigherThanTheValueRead(env e, uint256 aU, uint256 tU) {
    setupMvVenueSlice(e);

    bool twoStandIns = mvVenueSliceListsTheTwoStandIns();
    bool idsDistinct = mvVenueSliceIdsDistinct();
    uint256 stateA = _AycVenueA.stateCount();
    uint256 valueRead = _AycVenueA.valuationAt(stateA);
    uint256 watermarkBefore = _WaterfallMark.watermarkOf(_AycVenueA);

    uint256 y;
    uint256 newAU;
    uint256 shortfall;
    y, newAU, shortfall = _WaterfallMark.markYield(e, aU, tU);

    uint256 watermarkAfter = _WaterfallMark.watermarkOf(_AycVenueA);

    // UNSAFE: the registry lists the two stand-ins, a single venue is cut
    assert(twoStandIns && idsDistinct && watermarkAfter > watermarkBefore => watermarkAfter <= valueRead,
        "a mark raises a watermark no higher than the value it read");
}

// MV-HL-196: with the first venue silent, a mark books gain only past float and manager fees.
// NOTE: The mark reads the idle USDC and the second venue's value, and their sum has to pass both.
// NOTE: The ids are distinct as the core keeps them: currencyIdsUniqueForAnyId proves it over the core.
rule hlMvASilentVenueFundsNoGainOnAnotherVenue(env e, uint256 aU, uint256 tU) {
    setupMvVenueSlice(e);

    bool twoStandIns = mvVenueSliceListsTheTwoStandIns();
    bool idsDistinct = mvVenueSliceIdsDistinct();
    uint256 stateA = _AycVenueA.stateCount();
    bool firstSilent = _AycVenueA.refusesValuationAt(stateA) || _AycVenueA.refusesPriceUpdatedAtAt(stateA);
    uint256 stateB = _AycVenueB.stateCount();
    mathint secondValue = _AycVenueB.valuationAt(stateB);
    mathint idle = balanceOfERC20CVL(_WaterfallMark.usdcToken(), _WaterfallMark);

    uint256 y;
    uint256 newAU;
    uint256 shortfall;
    y, newAU, shortfall = _WaterfallMark.markYield(e, aU, tU);

    // UNSAFE: the registry lists the two stand-ins, a single venue is cut
    assert(twoStandIns && idsDistinct && firstSilent && idle + secondValue <= aU + tU => y == 0,
        "a silent first venue's held value funds no gain on the second venue");
}

// --- reachability ---

// MV-RC-11: the second venue can fund a payout after the first answers and refuses to pay.
rule rcMvFundCanDrawOnTheSecondVenueAfterTheFirstRefusesToPay(env e, uint256 amount) {
    setupMvVenueSlice(e);
    require(mvVenueSliceListsTheTwoStandIns(), "SCOPE: the registry lists the two stand-ins");
    uint256 stateA = _AycVenueA.stateCount();
    require(!_AycVenueA.refusesValuationAt(stateA) && _AycVenueA.valuationAt(stateA) > 0
        && _AycVenueA.refusesWithdrawAt(stateA),
        "SCOPE: the first venue answers a value and refuses to pay");

    address token = _WaterfallMark.usdcToken();
    uint256 secondCallsBefore = _AycVenueB.withdrawCalls();

    _WaterfallMark.fund(e, amount);

    mathint idleAfter = balanceOfERC20CVL(token, _WaterfallMark);
    uint256 secondCallsAfter = _AycVenueB.withdrawCalls();

    satisfy(secondCallsAfter > secondCallsBefore && idleAfter >= to_mathint(amount),
        "a payout can be funded past a venue that refuses to pay");
}

// MV-RC-12: the second venue can fund a payout after the first refuses its value read.
rule rcMvFundCanDrawOnTheSecondVenueAfterTheFirstIsSilent(env e, uint256 amount) {
    setupMvVenueSlice(e);
    require(mvVenueSliceListsTheTwoStandIns(), "SCOPE: the registry lists the two stand-ins");
    uint256 stateA = _AycVenueA.stateCount();
    require(_AycVenueA.refusesValuationAt(stateA), "SCOPE: the first venue refuses its value read");

    address token = _WaterfallMark.usdcToken();
    uint256 secondCallsBefore = _AycVenueB.withdrawCalls();

    _WaterfallMark.fund(e, amount);

    mathint idleAfter = balanceOfERC20CVL(token, _WaterfallMark);
    uint256 secondCallsAfter = _AycVenueB.withdrawCalls();

    satisfy(secondCallsAfter > secondCallsBefore && idleAfter >= to_mathint(amount),
        "a payout can be funded past a silent venue");
}

// --- reverts ---

// MV-RV-02: a payout skips a failing venue and draws on the next one that can pay.
// NOTE: A venue fails when its value read or its withdrawal refuses.
rule rvMvFundSkipsAVenueThatRefusesToPay(env e, uint256 amount) {
    setupMvVenueSliceFundCase(e);

    address token = _WaterfallMark.usdcToken();
    uint256 stateB = _AycVenueB.stateCount();
    mathint idle = balanceOfERC20CVL(token, _WaterfallMark);
    mathint delivered = _AycVenueB.deliveredAt(stateB);
    mathint heldBySecond = balanceOfERC20CVL(token, _AycVenueB);
    require(MV_SECOND_HOLDS_WHAT_IT_DELIVERS(heldBySecond, delivered));
    require(MV_IDLE_AND_SECOND_COVER_THE_PAYOUT(idle, delivered, amount));
    require(MV_GAS_COVERS_BOTH_ASKS(ghostMvGasLeft, currentContract.ayc.params[_AycVenueA].readGas,
        currentContract.ayc.params[_AycVenueA].writeGas, currentContract.ayc.params[_AycVenueB].readGas,
        currentContract.ayc.params[_AycVenueB].writeGas));

    _WaterfallMark.fund@withrevert(e, amount);

    assert(!lastReverted, "a payout skips a venue that refuses and draws on the next one");
}

// MV-RV-02a: after the first venue refuses, a payout refuses unless the second holds what it delivers.
rule rvMvFundRefusesWhenTheSecondVenueHoldsLessThanItDelivers(env e, uint256 amount) {
    setupMvVenueSliceFundCase(e);

    address token = _WaterfallMark.usdcToken();
    uint256 stateB = _AycVenueB.stateCount();
    require(to_mathint(balanceOfERC20CVL(token, _WaterfallMark)) < to_mathint(amount),
        "SCOPE: the payout passes the idle USDC, so fund asks the venues");
    mathint delivered = _AycVenueB.deliveredAt(stateB);
    mathint heldBySecond = balanceOfERC20CVL(token, _AycVenueB);
    require(!MV_SECOND_HOLDS_WHAT_IT_DELIVERS(heldBySecond, delivered));

    _WaterfallMark.fund@withrevert(e, amount);

    assert(lastReverted, "a second venue short of what it delivers cannot pay, and the payout refuses");
}

// MV-RV-02b: once the first venue refuses, payouts refuse when idle USDC and the second fall short.
rule rvMvFundRefusesWhenIdleAndTheSecondVenueFallShort(env e, uint256 amount) {
    setupMvVenueSliceFundCase(e);

    address token = _WaterfallMark.usdcToken();
    uint256 stateB = _AycVenueB.stateCount();
    mathint idle = balanceOfERC20CVL(token, _WaterfallMark);
    mathint delivered = _AycVenueB.deliveredAt(stateB);
    require(!MV_IDLE_AND_SECOND_COVER_THE_PAYOUT(idle, delivered, amount));

    _WaterfallMark.fund@withrevert(e, amount);

    assert(lastReverted, "a payout the idle USDC and the paying venue cannot reach refuses");
}

// MV-RV-02c: after the first venue refuses, a payout refuses when gas misses either venue's first ask.
rule rvMvFundRefusesWhenTheGasMissesAVenuesAsk(env e, uint256 amount) {
    setupMvVenueSliceFundCase(e);

    require(to_mathint(balanceOfERC20CVL(_WaterfallMark.usdcToken(), _WaterfallMark)) < to_mathint(amount),
        "SCOPE: the payout passes the idle USDC, so fund asks the venues");
    require(!MV_GAS_COVERS_BOTH_ASKS(ghostMvGasLeft, currentContract.ayc.params[_AycVenueA].readGas,
        currentContract.ayc.params[_AycVenueA].writeGas, currentContract.ayc.params[_AycVenueB].readGas,
        currentContract.ayc.params[_AycVenueB].writeGas));

    _WaterfallMark.fund@withrevert(e, amount);

    assert(lastReverted, "a payout whose gas misses a venue's ask refuses");
}
