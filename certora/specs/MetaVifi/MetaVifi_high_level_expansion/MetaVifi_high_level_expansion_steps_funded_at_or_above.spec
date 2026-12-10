// The RT a mint funds at a funding rate of one or more. Own file: by topic only; it could join high_level.

import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";
import "../setup/core/MetaVifi_high_level_definitions.spec";

// MV-HL-105: at a funding rate of one or more, an expansion's funded RT is at least the dollars paid in.
rule hlMvTheFundedRedemptionAtLeastOneIsAtLeastTheDollars(env e, bytes32 id, uint256 deltaU, uint256 lam) {
    require(id == ghostMvCurrencyIdOne, "SCOPE: the scene's currency");

    uint256 funded = _MetaVifi.fundedROf(e, id, deltaU, lam);

    assert(to_mathint(lam) >= WAD_MV_CVL() => funded >= deltaU,
        "at a funding rate of one or more the funded RT covers the dollars");
}
