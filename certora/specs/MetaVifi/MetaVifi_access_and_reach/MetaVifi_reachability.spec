// Mints under the oracle rate, claims and conversions in a pause, conversions by any caller. Own file: by topic only.

import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_reachability_cuts.spec";

// MV-RC-05: a minter can expand while the books' rate is under the oracle's and raise headroom.
// NOTE: The witness is found at one point, the print above the books' rate, at loop bound 1; its books are a model's.
rule rcMvExpansionBelowOracleRateRaisingHeadroomIsReachable(env e, bytes32 id, int256 amount, address recipient,
    bytes data)
{
    setupMetaVifiValidState(e);

    mathint oracleRate = ghostOgCvlRate256[ghostMvOneCurrencyRateSource][id];
    bool belowOracleRate = ghostERC20TotalSupply256[ghostMvOneCurrencyFt] * WAD_MV_CVL()
        < oracleRate * ghostERC20TotalSupply256[ghostMvOneCurrencyRt];
    mathint headroomBefore = ghostMvOneCurrencySU256
        - ghostERC20TotalSupply256[ghostMvOneCurrencyRt] / USDC_TO_WAD_MV_CVL();

    _MetaVifi.expansion(e, id, amount, recipient, data);

    mathint headroomAfter = ghostMvOneCurrencySU256
        - ghostERC20TotalSupply256[ghostMvOneCurrencyRt] / USDC_TO_WAD_MV_CVL();
    satisfy(belowOracleRate && headroomAfter > headroomBefore, "a mint below oR can grow the headroom");
}

// MV-RC-32: excess headroom can still be converted during a pause of the protocol or the currency.
rule rcMvConvertExcessHeadroomRunsWhilePaused(env e, bytes32 id) {
    setupMetaVifiValidState(e);
    require(id == ghostMvCurrencyIdOne, "SCOPE: the currency the one-currency books mirror");
    bool paused = to_mathint(e.block.timestamp) < ghostMvPausedUntil256
        || to_mathint(e.block.timestamp) < ghostMvOnePausedUntilOf256;
    mathint headroomBefore = ghostMvOneCurrencySU256
        - ghostERC20TotalSupply256[ghostMvOneCurrencyRt] / USDC_TO_WAD_MV_CVL();

    _MetaVifi.convertExcessHeadroom(e, id);

    mathint headroomAfter = ghostMvOneCurrencySU256
        - ghostERC20TotalSupply256[ghostMvOneCurrencyRt] / USDC_TO_WAD_MV_CVL();
    satisfy(paused && headroomAfter < headroomBefore,
        "an excess-headroom conversion can lower the headroom while the protocol or its currency is paused");
}

// MV-RC-49: a caller with no role can convert a currency's excess over a nonzero cap.
rule rcMvAnyCallerCanConvertExcessOverANonzeroCap(env e, bytes32 id) {
    setupMetaVifiValidState(e);
    require(id == ghostMvCurrencyIdOne, "SCOPE: the currency the one-currency books mirror");
    require(ghostERC20TotalSupply256[ghostMvOneCurrencyRt] >= 10^12,
        "SCOPE: a redemption supply of one USDC unit or more");
    bool noRole = e.msg.sender != ghostMvVault && e.msg.sender != ghostMvFactory && e.msg.sender != ghostMvKeeper
        && !VIFI_GOVERNANCE_ALLOWS(e.msg.sender, _MetaVifi, to_bytes4(sig:convertExcessHeadroom(bytes32).selector));
    mathint headroomBefore = ghostMvOneCurrencySU256
        - ghostERC20TotalSupply256[ghostMvOneCurrencyRt] / USDC_TO_WAD_MV_CVL();

    _MetaVifi.convertExcessHeadroom(e, id);

    mathint headroomAfter = ghostMvOneCurrencySU256
        - ghostERC20TotalSupply256[ghostMvOneCurrencyRt] / USDC_TO_WAD_MV_CVL();
    satisfy(noRole && headroomAfter < headroomBefore, "a no-role caller converts the escrow above a nonzero cap");
}
