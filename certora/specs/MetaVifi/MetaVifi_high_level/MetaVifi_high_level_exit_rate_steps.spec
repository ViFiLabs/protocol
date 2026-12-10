// An exit's exercise burn never lowers the books' rate. Own file: by topic only; it could join high_level.

import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";
import "../setup/core/MetaVifi_high_level_definitions.spec";

// MV-HL-03c: an exact-in exit's exercise burn, at the rate the exit reads, never lowers the books' rate.
rule hlMvTheExactInExitBookStepNeverLowersProtocolRate(env e, bytes32 id, uint256 optR, uint256 rate) {
    require(id == ghostMvCurrencyIdOne, "SCOPE: the scene's currency, whose supplies the rule reads");
    mathint fiatSupplyBefore = ghostERC20TotalSupply256[ghostMvOneCurrencyFt];
    mathint redemptionSupplyBefore = ghostERC20TotalSupply256[ghostMvOneCurrencyRt];
    require(redemptionSupplyBefore > 0
        && to_mathint(rate) == fiatSupplyBefore * WAD_MV_CVL() / redemptionSupplyBefore,
        "SCOPE: the exit's rate is the protocol rate it reads, CoreLib.pR, in VARQLib._exit");

    _MetaVifi.exitExactInBookStep(e, id, optR, rate);

    mathint fiatSupplyAfter = ghostERC20TotalSupply256[ghostMvOneCurrencyFt];
    mathint redemptionSupplyAfter = ghostERC20TotalSupply256[ghostMvOneCurrencyRt];
    assert(fiatSupplyAfter * redemptionSupplyBefore >= fiatSupplyBefore * redemptionSupplyAfter,
        "an exact-in exit's exercise never leaves less FT behind each RT");
}

// MV-HL-03d: an exact-out exit's exercise burn, at the rate the exit reads, never lowers the books' rate.
rule hlMvTheExactOutExitBookStepNeverLowersProtocolRate(env e, bytes32 id, uint256 usdcOut, uint256 rate) {
    require(id == ghostMvCurrencyIdOne, "SCOPE: the scene's currency, whose supplies the rule reads");
    mathint fiatSupplyBefore = ghostERC20TotalSupply256[ghostMvOneCurrencyFt];
    mathint redemptionSupplyBefore = ghostERC20TotalSupply256[ghostMvOneCurrencyRt];
    require(redemptionSupplyBefore > 0
        && to_mathint(rate) == fiatSupplyBefore * WAD_MV_CVL() / redemptionSupplyBefore,
        "SCOPE: the exit's rate is the protocol rate it reads, CoreLib.pR, in VARQLib._exitExactOut");

    _MetaVifi.exitExactOutBookStep(e, id, usdcOut, rate);

    mathint fiatSupplyAfter = ghostERC20TotalSupply256[ghostMvOneCurrencyFt];
    mathint redemptionSupplyAfter = ghostERC20TotalSupply256[ghostMvOneCurrencyRt];
    assert(fiatSupplyAfter * redemptionSupplyBefore >= fiatSupplyBefore * redemptionSupplyAfter,
        "an exact-out exit's exercise never leaves less FT behind each RT");
}
