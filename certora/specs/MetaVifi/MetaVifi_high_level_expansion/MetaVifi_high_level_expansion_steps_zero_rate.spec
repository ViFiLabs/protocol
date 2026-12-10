// The funding rate refuses a zero reference rate. Own file: by topic only; it could join high_level.

import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";
import "../setup/core/MetaVifi_high_level_definitions.spec";

// MV-UT-106: the funding rate refuses a zero reference rate rather than price at it.
rule utMvTheFundingRateRefusesAZeroReferenceRate(env e, bytes32 id) {
    _MetaVifi.lambdaOf@withrevert(e, id, 0);

    assert(lastReverted, "a zero oracle rate is refused, never priced");
}
