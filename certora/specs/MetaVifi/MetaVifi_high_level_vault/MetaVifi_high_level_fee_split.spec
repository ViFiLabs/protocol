// With no live Guarantor share the whole fee goes to the vault. Own file: by topic only; it could join high_level.

import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";
import "../setup/core/MetaVifi_high_level_definitions.spec";

// MV-UT-53: with no live Guarantor share, the fee split hands the whole fee to the vault's book.
rule utMvAFeeWithNoLiveShareGoesWhollyToTheVault(env e, bytes32 id, uint256 fee) {
    SETUP_MV(e, e);

    uint256 alphaShare;
    uint256 betaShare;
    uint256 liveShares;
    alphaShare, betaShare, liveShares = _MetaVifi.splitFeeOf(e, id, fee);

    assert(liveShares == 0 => alphaShare == fee && betaShare == 0,
        "alpha is the fee and beta zero when no share is live");
}
