// An expansion with the desk off mints at most its net dollars' worth of fiat. Own file: its run file brings this rule in.

import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";
import "../setup/core/MetaVifi_high_level_definitions.spec";
import "../setup/currency/MetaVifi_high_level_expansion_over_steps_cuts.spec";

// MV-HL-209: with the desk off, an expansion mints at most its net dollars' worth of fiat.
// UNSAFE: its example is one borrowed 1,000 USDC purchase, read, not run; we lose other purchases
rule hlMvAnExpansionWithTheDeskOffMintsItsFiatRoundedDown(env e, bytes32 id, int256 amount, address recipient,
    bytes data)
{
    setupMetaVifiValidState(e);

    bool deskOff = ghostMvOneOtcPremiumLimit128 == 0;
    mathint fiatSupplyBefore = ghostERC20TotalSupply256[ghostMvOneCurrencyFt];
    mathint oracleRate = ghostOgCvlRate256[ghostMvOneCurrencyRateSource][id];
    mathint gamma = ghostMvOneCurrencyGamma256;

    uint256 usdcIn;
    uint256 ftOut;
    usdcIn, ftOut = _MetaVifi.expansion(e, id, amount, recipient, data);

    mathint fee = (usdcIn * gamma + WAD_MV_CVL() - 1) / WAD_MV_CVL();
    assert(deskOff => (ghostERC20TotalSupply256[ghostMvOneCurrencyFt] - fiatSupplyBefore) * WAD_MV_CVL()
        <= (usdcIn - fee) * USDC_TO_WAD_MV_CVL() * oracleRate,
        "the minted fiat never exceeds the net dollars at the oracle rate");
}
