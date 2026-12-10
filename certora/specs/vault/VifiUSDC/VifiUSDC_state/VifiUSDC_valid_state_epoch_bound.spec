// The open redemption epoch's cutoff is at least one day times its number. Own file: by topic only.

import "VifiUSDC_valid_state.spec";

// VU-VS-50: the open redemption epoch's cutoff is at least one day times its number.
invariant openEpochCutoffAtLeastOneDayPerEpoch(env e)
    forall uint64 ep. to_mathint(ep) == ghostVuEpochIndex64
        => ghostVuEpochCutoffTime64[ep] >= ep * MIN_EPOCH_PARAM_VU_CVL()
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } {
    preserved with (env eFunc) {
        SETUP_VU(e, eFunc);
        requireInvariant epochLengthAtLeastMinimum(e);
    }
}
