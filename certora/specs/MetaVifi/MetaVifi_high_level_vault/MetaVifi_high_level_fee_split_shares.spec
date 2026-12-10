// With live shares the vault gets its share rounded down, the Guarantors the rest. Own file: by topic only.

import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";
import "../setup/core/MetaVifi_high_level_definitions.spec";

// MV-UT-77: a fee split with live shares gives the vault its share rounded down and the Guarantors the rest.
rule utMvAFeeSplitWithLiveSharesGivesTheVaultItsShareRoundedDown(env e, bytes32 id, uint256 fee) {
    SETUP_MV(e, e);
    require(id == ghostMvCurrencyIdOne, "SCOPE: the currency the one-currency books mirror");

    uint256 alphaShare;
    uint256 betaShare;
    uint256 liveShares;
    alphaShare, betaShare, liveShares = _MetaVifi.splitFeeOf(e, id, fee);

    assert(liveShares > 0 => alphaShare == fee * ghostMvOneCurrencyAlphaBps256 / 10000
        && alphaShare + betaShare == fee, "the vault takes its basis points of the fee, the Guarantors the rest");
}
