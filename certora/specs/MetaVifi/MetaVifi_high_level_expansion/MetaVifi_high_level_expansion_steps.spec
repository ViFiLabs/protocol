// The funding rate at or below the oracle rate, and the RT it funds. Own file: by topic only; it could join high_level.

import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";
import "../setup/core/MetaVifi_high_level_definitions.spec";

// MV-HL-02a: with the books' rate at or below the oracle's, the funding rate quoted at it never exceeds one.
rule hlMvTheFundingRateAtOrBelowOracleRateIsAtMostOne(env e, bytes32 id, uint256 rate) {
    require(id == ghostMvCurrencyIdOne, "SCOPE: the scene's currency, whose supplies the rule reads");
    bool atOrBelowOracleRate = ghostERC20TotalSupply256[ghostMvOneCurrencyFt] * WAD_MV_CVL()
        <= rate * ghostERC20TotalSupply256[ghostMvOneCurrencyRt];

    uint256 lam = _MetaVifi.lambdaOf(e, id, rate);

    assert(atOrBelowOracleRate => to_mathint(lam) <= WAD_MV_CVL(), "at pR at most oR the funding rate is at most one");
}

// MV-HL-02b: at a funding rate of one or less, an expansion's funded RT never exceeds the dollars paid in.
rule hlMvTheFundedRedemptionAtMostOneFundsNoSubsidy(env e, bytes32 id, uint256 deltaU, uint256 lam) {
    require(id == ghostMvCurrencyIdOne, "SCOPE: the scene's currency");

    uint256 funded = _MetaVifi.fundedROf(e, id, deltaU, lam);

    assert(to_mathint(lam) <= WAD_MV_CVL() => funded <= deltaU,
        "at a funding rate of at most one no redemption token is funded above the dollars paid");
}
