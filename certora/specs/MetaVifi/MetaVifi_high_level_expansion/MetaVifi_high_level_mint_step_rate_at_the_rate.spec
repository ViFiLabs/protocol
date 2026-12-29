// A mint at the oracle rate never raises the protocol rate. Own file: its run file brings this rule in.

import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";
import "../setup/core/MetaVifi_high_level_definitions.spec";

// MV-HL-246: at the oracle rate, mints never lift the protocol rate, nor lower it past rounding.
// NOTE: At the rate lambda is one and FT floors, so the exact form fails here.
rule hlMvAMintAtTheOracleRateKeepsTheProtocolRateWithinItsFiatFloor(env e, bytes32 id, uint256 usdcIn) {
    setupMetaVifiValidState(e);
    require(id == ghostMvCurrencyIdOne, "SCOPE: the scene's currency, whose supplies the rule reads");
    mathint rate = ghostOgCvlRate256[ghostMvOneCurrencyRateSource][id];
    mathint fiatBefore = ghostERC20TotalSupply256[ghostMvOneCurrencyFt];
    mathint redemptionBefore = ghostERC20TotalSupply256[ghostMvOneCurrencyRt];
    require(fiatBefore * 10^18 == rate * redemptionBefore, "SCOPE: the part at the oracle rate");

    _MetaVifi.mintLegsStep(e, id, usdcIn);

    mathint fiatAfter = ghostERC20TotalSupply256[ghostMvOneCurrencyFt];
    mathint redemptionAfter = ghostERC20TotalSupply256[ghostMvOneCurrencyRt];
    assert(fiatAfter * redemptionBefore <= fiatBefore * redemptionAfter
        && (fiatAfter + 1) * redemptionBefore >= fiatBefore * redemptionAfter,
        "at the rate a mint never lifts the ratio nor drops it past one FT wei");
}
