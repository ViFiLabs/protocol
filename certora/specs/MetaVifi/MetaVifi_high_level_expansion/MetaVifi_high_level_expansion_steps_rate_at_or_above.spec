// At or above the oracle rate the funding rate is one or more. Own file: by topic only; it could join high_level.

import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";
import "../setup/core/MetaVifi_high_level_definitions.spec";

// MV-HL-39: at pR at or above oR, the funding rate an expansion quotes is at least one, and one at equality.
rule hlMvTheFundingRateAtOrAboveOracleRateIsAtLeastOne(env e, bytes32 id, uint256 rate) {
    mathint fiatAtPar = ghostERC20TotalSupply256[ghostMvOneCurrencyFt] * WAD_MV_CVL();
    mathint redemptionAtRate = rate * ghostERC20TotalSupply256[ghostMvOneCurrencyRt];

    uint256 lam = _MetaVifi.lambdaOf(e, id, rate);

    assert(id == ghostMvCurrencyIdOne
        => (fiatAtPar >= redemptionAtRate => to_mathint(lam) >= WAD_MV_CVL())
            && (fiatAtPar == redemptionAtRate => to_mathint(lam) == WAD_MV_CVL()),
        "the quote is at least one above the oracle rate and one at par");
}
