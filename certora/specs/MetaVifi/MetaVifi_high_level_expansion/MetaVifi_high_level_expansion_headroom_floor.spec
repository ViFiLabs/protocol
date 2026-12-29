// An expansion leaves the escrow covering the redemption supply. Own file: its own cuts of the headroom cap.

import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";
import "../setup/core/MetaVifi_high_level_definitions.spec";
import "../setup/currency/MetaVifi_high_level_expansion_headroom_cap_cuts.spec";

// MV-HL-52: with the desk off, an expansion leaves the escrow covering its currency's RT supply.
// UNSAFE: an expansion the OTC desk fills, in part or whole, is not checked; we lose those fills
rule hlMvExpansionAtAnyFundingRateLeavesHeadroomNonNegative(env e, bytes32 id, int256 amount, address recipient,
    bytes data)
{
    setupMetaVifiValidState(e);
    require(id == ghostMvCurrencyIdOne, "SCOPE: the currency the one-currency books mirror");
    require(ghostMvOneOtcPremiumLimit128 == 0 && ghostMvOneOtcPRev128 == 0,
        "SCOPE: the desk off, so the VARQ leg fills it all");

    _MetaVifi.expansion(e, id, amount, recipient, data);

    assert(MV_HEADROOM() >= 0, "the escrow still covers the redemption supply at the USDC scale");
}
