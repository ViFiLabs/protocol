// A funding rate above one needs headroom above a billionth of the supply. Own file: by topic only; it could join high_level.

import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";
import "../setup/core/MetaVifi_high_level_definitions.spec";

// MV-UT-98: a funding rate above one needs headroom above a billionth of the redemption supply.
rule utMvAFundingRateAboveOneNeedsHeadroomAboveTheDustBar(env e, bytes32 id, uint256 rate) {
    mathint redemptionSupply = ghostERC20TotalSupply256[ghostMvOneCurrencyRt];
    mathint headroom = MV_HEADROOM();

    uint256 lam = _MetaVifi.lambdaOf(e, id, rate);

    assert(id == ghostMvCurrencyIdOne && to_mathint(lam) > WAD_MV_CVL()
        => headroom * USDC_TO_WAD_MV_CVL() > redemptionSupply * EPSILON_MV_CVL() / WAD_MV_CVL(),
        "a subsidy needs headroom above the dust bar");
}
