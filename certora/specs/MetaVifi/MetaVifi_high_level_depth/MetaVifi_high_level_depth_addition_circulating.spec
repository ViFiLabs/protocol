// A depth addition keeps the circulating fiat. Own file: by topic only; it could join high_level.

import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";
import "../setup/core/MetaVifi_high_level_definitions.spec";

// MV-UT-73: a depth addition keeps the circulating fiat, the supply less the PoolManager's and the parked fiat.
rule utMvDepthAdditionKeepsTheCirculatingFiat(env e, bytes32 id, uint256 usdcFromHub) {
    setupMetaVifiValidState(e);
    require(id == ghostMvCurrencyIdOne, "SCOPE: the currency the one-currency books mirror");

    address ft = ghostMvOneCurrencyFt;
    address pm = _MetaVifi.poolManager();
    mathint circulatingBefore = ghostERC20TotalSupply256[ft] - ghostERC20Balances128[ft][pm]
        - ghostMvOneCurrencyZF256;

    _MetaVifi.addDepth(e, id, usdcFromHub);

    assert(ghostERC20TotalSupply256[ft] - ghostERC20Balances128[ft][pm] - ghostMvOneCurrencyZF256
        == circulatingBefore, "every fiat token minted is parked or paid into the pool");
}
