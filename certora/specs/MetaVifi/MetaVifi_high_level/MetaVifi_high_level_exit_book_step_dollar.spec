// An exact-in exit's book step takes one dollar of escrow per token. Own file: by topic only; it could join high_level.

import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";
import "../setup/core/MetaVifi_high_level_definitions.spec";

// MV-HL-22: an exact-in exit's book step takes one dollar of escrow per redemption token and books its fee.
rule hlMvTheExactInExitBookStepTakesOneDollarPerRedemptionToken(env e, bytes32 id, uint256 optR, uint256 rate) {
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
    mathint feeBooksBefore = ghostMvOneCurrencyQU256 + ghostMvOneCurrencyBU256;
    mathint headroomBefore = MV_HEADROOM();

    uint256 usdcOut = _MetaVifi.exitExactInBookStep(e, id, optR, rate);

    mathint redeemed = optR / USDC_TO_WAD_MV_CVL();
    mathint headroomAfter = MV_HEADROOM();
    assert(ghostMvOneCurrencySU256 == escrowBefore - redeemed,
        "the escrow falls by one dollar per redemption token exercised, floored");
    assert(headroomBefore <= headroomAfter && headroomAfter <= headroomBefore + 1,
        "the headroom stays as it was or one unit higher");
    assert(ghostMvOneCurrencyQU256 + ghostMvOneCurrencyBU256 - feeBooksBefore == redeemed - usdcOut,
        "the fee books take what the exit keeps back from the dollars redeemed");
}
