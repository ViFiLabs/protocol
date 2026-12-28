// The reservation the float holds, and the fee split with live shares. Own file: by topic only.

import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";
import "../setup/core/MetaVifi_high_level_definitions.spec";

// The part of the vault's reservation the float holds: the reservation, capped at the float.
definition MV_RESERVATION_THE_FLOAT_HOLDS() returns mathint =
    ghostMvAU256 < ghostMvAResU256 ? ghostMvAU256 : ghostMvAResU256;

// --- high_level ---

// MV-HL-207: with live shares, a fee split rounds the vault's share down; Guarantors get the rest.
rule hlMvAFeeSplitWithLiveSharesGivesTheVaultItsShareRoundedDown(env e, bytes32 id, uint256 fee) {
    SETUP_MV(e, e);
    require(id == ghostMvCurrencyIdOne, "SCOPE: the currency the one-currency books mirror");

    uint256 alphaShare;
    uint256 betaShare;
    uint256 liveShares;
    alphaShare, betaShare, liveShares = _MetaVifi.splitFeeOf(e, id, fee);

    assert(liveShares > 0 => alphaShare == fee * ghostMvOneCurrencyAlphaBps256 / 10000
        && alphaShare + betaShare == fee, "the vault takes its basis points of the fee, the Guarantors the rest");
}
