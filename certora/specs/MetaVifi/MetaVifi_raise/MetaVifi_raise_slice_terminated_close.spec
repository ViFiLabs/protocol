// A forced termination never closes a terminated currency. Own file: by topic only; it could join raise_slice_close_covered.

import "../../shared/math.spec";
import "../../shared/tokens/erc20.spec";
import "../setup/waterfall/MetaVifi_waterfall_slice_venues.spec";
import "../setup/depth/MetaVifi_raise_slice_definitions.spec";

// MV-UT-123: a forced termination never closes a currency that is already terminated.
rule utMvAForcedTerminationNeverClosesATerminatedCurrency(env e, bytes32 id) {
    setupMvRaiseSlice(id);
    require(_MetaVifiRaise.isTerminated(id), "SCOPE: a currency terminated before the call");
    ghostRaiseSliceClosed = false;

    _MetaVifiRaise.forceTermination(e, id);

    assert(!ghostRaiseSliceClosed, "a terminated currency is never closed again");
}
