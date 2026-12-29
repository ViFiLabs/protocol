// An exit's book step: the escrow, the fee books, the payout and the books' rate. Own file: the book step harness.

import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";
import "../setup/core/MetaVifi_high_level_definitions.spec";

// MV-HL-03c: an exact-in exit's burn, at the rate the exit reads, never lowers the protocol rate.
// UNSAFE: only the exit's own booking is checked; we lose the pool swap, the callback and the payout
rule hlMvTheExactInExitBookStepNeverLowersProtocolRate(env e, bytes32 id, uint256 optR, uint256 rate,
    uint256 available) {
    require(id == ghostMvCurrencyIdOne, "SCOPE: the scene's currency, whose supplies the rule reads");
    mathint fiatSupplyBefore = ghostERC20TotalSupply256[ghostMvOneCurrencyFt];
    mathint redemptionSupplyBefore = ghostERC20TotalSupply256[ghostMvOneCurrencyRt];
    require(redemptionSupplyBefore > 0
        && to_mathint(rate) == fiatSupplyBefore * WAD_MV_CVL() / redemptionSupplyBefore,
        "SCOPE: the exit's rate is the protocol rate it reads, CoreLib.pR, in VARQLib._vpammExit");

    _MetaVifi.exitExactInBookStep(e, id, optR, rate, available);

    mathint fiatSupplyAfter = ghostERC20TotalSupply256[ghostMvOneCurrencyFt];
    mathint redemptionSupplyAfter = ghostERC20TotalSupply256[ghostMvOneCurrencyRt];
    assert(fiatSupplyAfter * redemptionSupplyBefore >= fiatSupplyBefore * redemptionSupplyAfter,
        "an exact-in exit's exercise never leaves less FT behind each RT");
}

// MV-HL-03d: an exact-out exit's burn, at the rate the exit reads, never lowers the protocol rate.
// UNSAFE: only the exit's own booking is checked; we lose the pool swap, the callback and the payout
rule hlMvTheExactOutExitBookStepNeverLowersProtocolRate(env e, bytes32 id, uint256 usdcOut, uint256 rate) {
    require(id == ghostMvCurrencyIdOne, "SCOPE: the scene's currency, whose supplies the rule reads");
    mathint fiatSupplyBefore = ghostERC20TotalSupply256[ghostMvOneCurrencyFt];
    mathint redemptionSupplyBefore = ghostERC20TotalSupply256[ghostMvOneCurrencyRt];
    require(redemptionSupplyBefore > 0
        && to_mathint(rate) == fiatSupplyBefore * WAD_MV_CVL() / redemptionSupplyBefore,
        "SCOPE: the exit's rate is the protocol rate it reads, CoreLib.pR, in VARQLib._vpammExitExactOut");

    _MetaVifi.exitExactOutBookStep(e, id, usdcOut, rate);

    mathint fiatSupplyAfter = ghostERC20TotalSupply256[ghostMvOneCurrencyFt];
    mathint redemptionSupplyAfter = ghostERC20TotalSupply256[ghostMvOneCurrencyRt];
    assert(fiatSupplyAfter * redemptionSupplyBefore >= fiatSupplyBefore * redemptionSupplyAfter,
        "an exact-out exit's exercise never leaves less FT behind each RT");
}

// MV-HL-22: an exact-in exit's booking takes one dollar of escrow per RT it burns, rounded down.
// UNSAFE: only the exit's own booking is checked; we lose the pool swap, the callback and the payout
rule hlMvTheExactInExitBookStepTakesOneDollarPerRedemptionToken(env e, bytes32 id, uint256 optR, uint256 rate,
    uint256 available) {
    require(id == ghostMvCurrencyIdOne, "SCOPE: the scene's currency, whose supplies the rule reads");
    address ft = ghostMvOneCurrencyFt;
    address rt = ghostMvOneCurrencyRt;
    require(ft != rt, "TRUSTED: ViFiFactory makes both legs fresh and apart");
    mathint fiatSupplyBefore = ghostERC20TotalSupply256[ghostMvOneCurrencyFt];
    mathint redemptionSupplyBefore = ghostERC20TotalSupply256[ghostMvOneCurrencyRt];
    require(redemptionSupplyBefore > 0
        && to_mathint(rate) == fiatSupplyBefore * WAD_MV_CVL() / redemptionSupplyBefore,
        "SCOPE: the exit's rate is the protocol rate it reads");
    mathint escrowBefore = ghostMvOneCurrencySU256;

    _MetaVifi.exitExactInBookStep(e, id, optR, rate, available);

    mathint exercised = redemptionSupplyBefore - ghostERC20TotalSupply256[ghostMvOneCurrencyRt];
    mathint redeemed = exercised / USDC_TO_WAD_MV_CVL();
    assert(ghostMvOneCurrencySU256 == escrowBefore - redeemed,
        "the escrow falls by one dollar per redemption token exercised, floored");
}

// MV-HL-22a: an exact-in exit's booking leaves the headroom as it was or one raw unit higher.
// UNSAFE: only the exit's own booking is checked; we lose the pool swap, the callback and the payout
rule hlMvTheExactInExitBookStepRaisesTheHeadroomByAtMostOneUnit(env e, bytes32 id, uint256 optR, uint256 rate,
    uint256 available) {
    require(id == ghostMvCurrencyIdOne, "SCOPE: the scene's currency, whose supplies the rule reads");
    address ft = ghostMvOneCurrencyFt;
    address rt = ghostMvOneCurrencyRt;
    require(ft != rt, "TRUSTED: ViFiFactory makes both legs fresh and apart");
    mathint fiatSupplyBefore = ghostERC20TotalSupply256[ghostMvOneCurrencyFt];
    mathint redemptionSupplyBefore = ghostERC20TotalSupply256[ghostMvOneCurrencyRt];
    require(redemptionSupplyBefore > 0
        && to_mathint(rate) == fiatSupplyBefore * WAD_MV_CVL() / redemptionSupplyBefore,
        "SCOPE: the exit's rate is the protocol rate it reads");
    mathint headroomBefore = MV_HEADROOM();

    _MetaVifi.exitExactInBookStep(e, id, optR, rate, available);

    mathint headroomAfter = MV_HEADROOM();
    assert(headroomBefore <= headroomAfter && headroomAfter <= headroomBefore + 1,
        "the headroom stays as it was or one unit higher");
}

// MV-HL-22b: an exact-in exit's booking puts all it keeps of the redeemed dollars in fees.
// UNSAFE: only the exit's own booking is checked; we lose the pool swap, the callback and the payout
rule hlMvTheExactInExitBookStepBooksWhatItKeepsBackAsFees(env e, bytes32 id, uint256 optR, uint256 rate,
    uint256 available) {
    require(id == ghostMvCurrencyIdOne, "SCOPE: the scene's currency, whose supplies the rule reads");
    address ft = ghostMvOneCurrencyFt;
    address rt = ghostMvOneCurrencyRt;
    require(ft != rt, "TRUSTED: ViFiFactory makes both legs fresh and apart");
    mathint fiatSupplyBefore = ghostERC20TotalSupply256[ghostMvOneCurrencyFt];
    mathint redemptionSupplyBefore = ghostERC20TotalSupply256[ghostMvOneCurrencyRt];
    require(redemptionSupplyBefore > 0
        && to_mathint(rate) == fiatSupplyBefore * WAD_MV_CVL() / redemptionSupplyBefore,
        "SCOPE: the exit's rate is the protocol rate it reads");
    mathint feeBooksBefore = ghostMvOneCurrencyQU256 + ghostMvOneCurrencyBU256;

    uint256 usdcOut = _MetaVifi.exitExactInBookStep(e, id, optR, rate, available);

    mathint exercised = redemptionSupplyBefore - ghostERC20TotalSupply256[ghostMvOneCurrencyRt];
    mathint redeemed = exercised / USDC_TO_WAD_MV_CVL();
    assert(ghostMvOneCurrencyQU256 + ghostMvOneCurrencyBU256 - feeBooksBefore == redeemed - usdcOut,
        "the fee books take what the exit keeps back from the dollars redeemed");
}

// MV-HL-47: an exact-out exit's booking takes the gross from escrow, all but the payout into fees.
// UNSAFE: only the exit's own booking is checked; we lose the pool swap, the callback and the payout
rule hlMvTheExactOutExitBookStepTakesTheGrossAndBooksItsFee(env e, bytes32 id, uint256 usdcOut, uint256 rate) {
    require(id == ghostMvCurrencyIdOne, "SCOPE: the scene's currency, whose supplies the rule reads");
    mathint fiatSupplyBefore = ghostERC20TotalSupply256[ghostMvOneCurrencyFt];
    mathint redemptionSupplyBefore = ghostERC20TotalSupply256[ghostMvOneCurrencyRt];
    require(redemptionSupplyBefore > 0
        && to_mathint(rate) == fiatSupplyBefore * WAD_MV_CVL() / redemptionSupplyBefore,
        "SCOPE: the exit's rate is the protocol rate it reads");
    mathint escrowBefore = ghostMvOneCurrencySU256;
    mathint feeBooksBefore = ghostMvOneCurrencyQU256 + ghostMvOneCurrencyBU256;

    _MetaVifi.exitExactOutBookStep(e, id, usdcOut, rate);

    mathint taken = escrowBefore - ghostMvOneCurrencySU256;
    assert(taken >= usdcOut && ghostMvOneCurrencyQU256 + ghostMvOneCurrencyBU256 - feeBooksBefore == taken - usdcOut,
        "the escrow pays the gross and the fee books take it less the net");
}

// MV-HL-208: an exact-in exit's booking pays at most its RT's dollars less the fee.
// NOTE: The factory admits a fee rate of at most 0.05, far under one whole.
// UNSAFE: only the exit's own booking is checked; we lose the pool swap, the callback and the payout
rule hlMvTheExactInExitBookStepPaysAtMostTheNetDollars(env e, bytes32 id, uint256 optR, uint256 rate,
    uint256 available) {
    require(id == ghostMvCurrencyIdOne, "SCOPE: the scene's currency, whose supplies the rule reads");
    mathint fiatSupplyBefore = ghostERC20TotalSupply256[ghostMvOneCurrencyFt];
    mathint redemptionSupplyBefore = ghostERC20TotalSupply256[ghostMvOneCurrencyRt];
    require(redemptionSupplyBefore > 0
        && to_mathint(rate) == fiatSupplyBefore * WAD_MV_CVL() / redemptionSupplyBefore,
        "SCOPE: the exit's rate is the protocol rate it reads");
    mathint gamma = ghostMvOneCurrencyGamma256;

    uint256 usdcOut = _MetaVifi.exitExactInBookStep(e, id, optR, rate, available);

    assert(gamma <= WAD_MV_CVL() => usdcOut * USDC_TO_WAD_MV_CVL() * WAD_MV_CVL() <= optR * (WAD_MV_CVL() - gamma),
        "the exit pays no more than its tokens' dollars after the fee rate");
}
