// Below the oracle rate a mint lowers the rate by its fiat floor at most. Own file: by topic only; it could join high_level.

import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";
import "../setup/core/MetaVifi_high_level_definitions.spec";

// MV-UT-131: below the oracle rate a mint never lowers the protocol rate by more than its fiat leg's floor.
// NOTE: On the mint step, the one supply move an expansion makes.
rule utMvAMintBelowTheOracleRateNeverLowersTheProtocolRatePastItsFiatFloor(env e, bytes32 id, uint256 usdcIn) {
    setupMetaVifiValidState(e);
    require(id == ghostMvCurrencyIdOne, "SCOPE: the scene's currency, whose supplies the rule reads");
    mathint rate = ghostOgCvlRate256[ghostMvOneCurrencyRateSource][id];
    mathint fiatBefore = ghostERC20TotalSupply256[ghostMvOneCurrencyFt];
    mathint redemptionBefore = ghostERC20TotalSupply256[ghostMvOneCurrencyRt];

    _MetaVifi.mintLegsStep(e, id, usdcIn);

    mathint fiatAfter = ghostERC20TotalSupply256[ghostMvOneCurrencyFt];
    mathint redemptionAfter = ghostERC20TotalSupply256[ghostMvOneCurrencyRt];
    assert(fiatBefore * 10^18 < rate * redemptionBefore
        => (fiatAfter + 1) * redemptionBefore >= fiatBefore * redemptionAfter,
        "below the rate a mint loses at most one fiat wei of the ratio");
}

