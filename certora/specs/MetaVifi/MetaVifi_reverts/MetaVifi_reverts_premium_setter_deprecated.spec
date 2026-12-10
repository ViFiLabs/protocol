// The deprecated premium limit setter reverts on every call. Own file: the reverts conf's booked rules stay as run.

import "../setup/core/MetaVifi_reverts_definitions.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";

// MV-RV-251: the deprecated OTC premium limit setter reverts for every caller and argument.
// NOTE: No setup: the selector reverts before it reads any state.
rule rvMvSetOtcPremiumLimitRevertsForEveryCallerAndArgument(env e, bytes32 ccy, uint256 premiumLimit) {
    _MetaVifi.setOtcPremiumLimit@withrevert(e, ccy, premiumLimit);

    assert(lastReverted, "the deprecated premium limit setter never returns");
}
