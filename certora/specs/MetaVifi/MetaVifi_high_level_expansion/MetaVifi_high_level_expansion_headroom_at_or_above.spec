// Expansion headroom at or above the oracle rate, over its two proved sizing steps. Own file: its own step cuts.

import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";
import "../setup/core/MetaVifi_high_level_definitions.spec";
import "../setup/currency/MetaVifi_high_level_expansion_at_or_above_steps_cuts.spec";

// MV-HL-106: at or above the oracle rate, a desk-off expansion never raises headroom.
// UNSAFE: an expansion the OTC desk fills, in part or whole, is not checked; we lose those fills
rule hlMvExpansionAtOrAboveOracleRateNeverRaisesHeadroom(env e, bytes32 id, int256 amount, address recipient,
    bytes data)
{
    setupMetaVifiValidState(e);
    require(id == ghostMvCurrencyIdOne, "SCOPE: the currency the one-currency books mirror");
    require(ghostMvOneOtcPremiumLimit128 == 0 && ghostMvOneOtcPRev128 == 0,
        "SCOPE: the desk off, so the VARQ leg fills it all");
    mathint oracleRate = ghostOgCvlRate256[ghostMvOneCurrencyRateSource][id];
    bool atOrAboveOracleRate = ghostERC20TotalSupply256[ghostMvOneCurrencyFt] * WAD_MV_CVL()
        >= oracleRate * ghostERC20TotalSupply256[ghostMvOneCurrencyRt];
    mathint headroomBefore = MV_HEADROOM();

    _MetaVifi.expansion(e, id, amount, recipient, data);

    mathint headroomAfter = MV_HEADROOM();
    assert(atOrAboveOracleRate => headroomAfter <= headroomBefore,
        "at pR at or above oR an expansion never raises headroom");
}

// MV-RC-268: an expansion can complete from a protocol rate at or above the oracle's.
rule rcMvAnExpansionAtOrAboveTheOracleRateCanComplete(env e, bytes32 id, int256 amount, address recipient,
    bytes data)
{
    setupMetaVifiValidState(e);
    require(id == ghostMvCurrencyIdOne, "SCOPE: the currency the one-currency books mirror");
    require(ghostMvOneOtcPremiumLimit128 == 0 && ghostMvOneOtcPRev128 == 0,
        "SCOPE: the desk off, so the VARQ leg fills it all");
    mathint oracleRate = ghostOgCvlRate256[ghostMvOneCurrencyRateSource][id];
    bool atOrAboveOracleRate = ghostERC20TotalSupply256[ghostMvOneCurrencyFt] * WAD_MV_CVL()
        >= oracleRate * ghostERC20TotalSupply256[ghostMvOneCurrencyRt];

    _MetaVifi.expansion(e, id, amount, recipient, data);

    satisfy(atOrAboveOracleRate, "an expansion completes with the books' rate at or above the oracle's");
}
