// An exact-in exit's book step pays at most its net, for a fee rate up to one. Own file: by topic only; it could join high_level.

import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";
import "../setup/core/MetaVifi_high_level_definitions.spec";

// MV-UT-78: an exact-in exit's book step pays at most its net dollars, for a fee rate of at most one whole.
// NOTE: The factory admits a fee rate of at most 0.05, far under one whole.
rule utMvTheExactInExitBookStepPaysAtMostTheNetDollars(env e, bytes32 id, uint256 optR, uint256 rate) {
    require(id == ghostMvCurrencyIdOne, "SCOPE: the scene's currency, whose supplies the rule reads");
    mathint fiatSupplyBefore = ghostERC20TotalSupply256[ghostMvOneCurrencyFt];
    mathint redemptionSupplyBefore = ghostERC20TotalSupply256[ghostMvOneCurrencyRt];
    require(redemptionSupplyBefore > 0
        && to_mathint(rate) == fiatSupplyBefore * WAD_MV_CVL() / redemptionSupplyBefore,
        "SCOPE: the exit's rate is the protocol rate it reads");
    mathint gamma = ghostMvOneCurrencyGamma256;

    uint256 usdcOut = _MetaVifi.exitExactInBookStep(e, id, optR, rate);

    assert(gamma <= WAD_MV_CVL() => usdcOut * USDC_TO_WAD_MV_CVL() * WAD_MV_CVL() <= optR * (WAD_MV_CVL() - gamma),
        "the exit pays no more than its tokens' dollars after the fee rate");
}
