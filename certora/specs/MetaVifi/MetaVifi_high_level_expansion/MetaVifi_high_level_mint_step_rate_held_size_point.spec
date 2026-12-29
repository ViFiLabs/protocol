// One held-size point: a mint from below the oracle rate never ends past it. Own file: that point, as a twin.

import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";
import "../setup/core/MetaVifi_high_level_definitions.spec";

// MV-HL-248a: at one point, a mint from below the oracle rate passes it only by rounding.
// NOTE: Shown at one pinned point: a fresh oracle rate of 5e18, F 4.5e24, R 1e24 and two million USDC in.
// UNSAFE: only oracle rate 5 with 4.5 million fiat and 1 million redemption tokens is checked; we lose all others
// UNSAFE: the mint pays in exactly 2,000,000 USDC; we lose every other size
rule hlMvAMintFromBelowTheOracleRateNeverCarriesTheProtocolRatePastItAtTheHeldSizePoint(env e, bytes32 id,
    uint256 usdcIn) {
    setupMetaVifiValidState(e);
    require(id == ghostMvCurrencyIdOne, "SAFE: binds the scene's currency, whose supplies it reads");
    require(ghostOgCvlRate256[ghostMvOneCurrencyRateSource][id] == 5000000000000000000,
        "UNSAFE: the oracle rate at 5e18, the entry's held size");
    require(!ogIsStaleCVL(ghostMvOneCurrencyRateSource, id, e), "SCOPE: a fresh rate");
    require(ghostERC20TotalSupply256[ghostMvOneCurrencyFt] == 4500000000000000000000000
        && ghostERC20TotalSupply256[ghostMvOneCurrencyRt] == 1000000000000000000000000,
        "UNSAFE: the entry's supplies, F 4.5e24 and R 1e24");
    require(usdcIn == 2000000000000, "UNSAFE: two million USDC in");
    mathint rate = ghostOgCvlRate256[ghostMvOneCurrencyRateSource][id];
    mathint fiatBefore = ghostERC20TotalSupply256[ghostMvOneCurrencyFt];
    mathint redemptionBefore = ghostERC20TotalSupply256[ghostMvOneCurrencyRt];

    _MetaVifi.mintLegsStep(e, id, usdcIn);

    mathint fiatAfter = ghostERC20TotalSupply256[ghostMvOneCurrencyFt];
    mathint redemptionAfter = ghostERC20TotalSupply256[ghostMvOneCurrencyRt];
    assert(fiatBefore * 10^18 < rate * redemptionBefore
        => fiatAfter * 10^18 <= rate * (redemptionAfter + 1) + usdcIn * 10^12 * (10^18 + rate) / 10^18,
        "from below the rate a mint never ends past it");
}
