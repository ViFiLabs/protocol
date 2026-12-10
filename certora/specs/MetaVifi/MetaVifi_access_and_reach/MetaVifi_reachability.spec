// What the core can still do: an expansion under the oracle rate, a claim or a conversion in a pause. Own file: by topic only.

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

// MV-RC-21: a terminated currency's fiat claim can still pay out during a protocol or currency pause.
rule rcMvClaimFiatPaysWhilePaused(env e, bytes32 id, uint256 fiatAmount) {
    setupMetaVifiValidState(e);
    require(id == ghostMvCurrencyIdOne, "SCOPE: the currency the one-currency books mirror");
    bool paused = to_mathint(e.block.timestamp) < ghostMvPausedUntil256
        || to_mathint(e.block.timestamp) < ghostMvOnePausedUntilOf256;

    uint256 usdcOut = _MetaVifi.claimFiat(e, id, fiatAmount);

    satisfy(paused && usdcOut > 0, "a fiat claim can pay its holder while the protocol or its currency is paused");
}

// MV-RC-32: converting excess headroom can still lower it during a pause of the protocol or of the currency.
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
