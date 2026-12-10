// A depth addition mints at the oracle and funding rates within the cap. Own file: by topic; it could join high_level.

import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";
import "../setup/core/MetaVifi_high_level_definitions.spec";

// MV-HL-65: a depth addition mints FT at the oracle rate and RT at the funding rate within the headroom cap.
// NOTE: Rate and cap read before the call, by the views an expansion's mint runs.
rule hlMvDepthAdditionMintsAtTheOracleRateAndFundingRate(env e, bytes32 id, uint256 usdcFromHub) {
    setupMetaVifiValidState(e);
    require(id == ghostMvCurrencyIdOne, "SCOPE: the currency the one-currency books mirror");

    uint256 rate = ghostOgCvlRate256[ghostMvOneCurrencyRateSource][id];
    mathint deltaU = usdcFromHub * USDC_TO_WAD_MV_CVL();
    uint256 lam = _MetaVifi.lambdaOf(e, id, rate);
    uint256 funded = _MetaVifi.fundedROf(e, id, require_uint256(deltaU), lam);
    mathint fiatBefore = ghostERC20TotalSupply256[ghostMvOneCurrencyFt];
    mathint redemptionBefore = ghostERC20TotalSupply256[ghostMvOneCurrencyRt];

    _MetaVifi.addDepth(e, id, usdcFromHub);

    assert(ghostERC20TotalSupply256[ghostMvOneCurrencyFt] - fiatBefore == deltaU * rate / WAD_MV_CVL()
        && ghostERC20TotalSupply256[ghostMvOneCurrencyRt] - redemptionBefore == to_mathint(funded),
        "each supply rises by exactly its leg at the rates read before");
}
