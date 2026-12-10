import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";
import "../setup/core/MetaVifi_high_level_definitions.spec";
import "../setup/currency/MetaVifi_drained_point.spec";

// MV-UT-142: a depth addition on a drained pool pools nothing and leaves the pool without liquidity.
// NOTE: At the drained point: no position, xR 0, the registration's price kept.
rule utMvDepthAdditionOnADrainedPoolPoolsNothing(env e, bytes32 id, uint256 usdcFromHub) {
    setupMetaVifiValidState(e);
    require(id == ghostMvCurrencyIdOne, "SCOPE: the currency the one-currency books mirror");
    mvPinDrainedPoint(e);

    address pm = _MetaVifi.poolManager();
    bytes32 pid = ghostPoolManagerPoolId(ghostMvOneCurrencyVpammKeyCurrency0, ghostMvOneCurrencyVpammKeyCurrency1,
        require_uint24(ghostMvOneCurrencyVpammKeyFee24), require_int24(ghostMvOneCurrencyVpammKeyTickSpacing24),
        ghostMvOneCurrencyVpammKeyHooks);
    bytes32 position = ghostPoolManagerPositionKey(_MetaVifi, -887220, 887220, to_bytes32(0));

    uint256 rPooled;
    uint256 fPooled;
    rPooled, fPooled = _MetaVifi.addDepth(e, id, usdcFromHub);

    assert(rPooled == 0 && fPooled == 0 && ghostPoolManagerLiquidity128[pm][pid] == 0
        && ghostPoolManagerPositionLiquidity128[pm][pid][position] == 0,
        "a depth addition on a drained pool pools nothing");
}

// MV-RC-63: at the drained point, a depth addition of hub dollars returns.
rule rcMvADepthAdditionReturnsAtTheDrainedPoint(env e, bytes32 id, uint256 usdcFromHub) {
    setupMetaVifiValidState(e);
    require(id == ghostMvCurrencyIdOne, "SCOPE: the currency the one-currency books mirror");
    mvPinDrainedPoint(e);

    uint256 rPooled;
    uint256 fPooled;
    rPooled, fPooled = _MetaVifi.addDepth(e, id, usdcFromHub);

    satisfy(usdcFromHub > 0, "a depth addition of hub dollars returns at the drained point");
}
