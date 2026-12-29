// Expansion headroom over its two sizing steps, with its witness in place of the vacuity check. Own file: the witness.

import "../MetaVifi_high_level/MetaVifi_high_level.spec";
import "../setup/currency/MetaVifi_high_level_expansion_over_steps_cuts.spec";

use rule hlMvExpansionAtOrBelowOracleRateNeverLowersHeadroom;

// MV-RC-249: an expansion can complete from a protocol rate at or below the oracle's.
rule rcMvAnExpansionAtOrBelowTheOracleRateCanComplete(env e, bytes32 id, int256 amount, address recipient,
    bytes data)
{
    setupMetaVifiValidState(e);

    mathint oracleRate = ghostOgCvlRate256[ghostMvOneCurrencyRateSource][id];
    bool atOrBelowOracleRate = ghostERC20TotalSupply256[ghostMvOneCurrencyFt] * WAD_MV_CVL()
        <= oracleRate * ghostERC20TotalSupply256[ghostMvOneCurrencyRt];

    _MetaVifi.expansion(e, id, amount, recipient, data);

    satisfy(atOrBelowOracleRate, "an expansion completes with the books' rate at or below the oracle's");
}
