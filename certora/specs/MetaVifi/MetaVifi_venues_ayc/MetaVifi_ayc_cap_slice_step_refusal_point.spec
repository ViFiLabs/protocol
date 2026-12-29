// A cap raise past one step is refused, a raise of one step passes. Own file: its own start.

import "../../shared/env.spec";
import "../../shared/math.spec";
import "../../ayc/BaseAYCAdapter/setup/BaseAYCAdapter_cvl.spec";
import "../setup/venues/MetaVifi_ayc_cap_slice_step_refusal_point_definitions.spec";

// --- reachability ---

// MV-RC-315: a cap raise of 37,500 USDC is refused where one step allows 22,500.
// NOTE: The start is worked out by hand from the client's config and the code; no run plays the deposits before it.
rule rcMvACapRaisePastOneStepIsRefusedWhereOneStepPasses(env e) {
    setupMvStepRefusal(e);
    bool twoStandIns = mvAycCapSliceListsTheTwoStandIns();
    mathint oldCap = _AycSlice.exposureCapOf(_AycVenueB);
    mathint aum = _AycSlice.aumOf(e);
    mathint ceiling = aum * _AycSlice.rampCeilingBps() / 10000;
    mathint step = aum * _AycSlice.rampStepBps() / 10000;

    _AycSlice.stepAdapterCap@withrevert(e, _AycVenueB, MV_STEP_REFUSAL_CAP_PAST_THE_STEP());
    bool refused = lastReverted;

    // The same call at the step itself goes through, so nothing but the raise's size refused the first.
    _AycSlice.stepAdapterCap(e, _AycVenueB, MV_STEP_REFUSAL_CAP_AT_THE_STEP());

    satisfy(twoStandIns && refused && step == 22500000000
        && MV_STEP_REFUSAL_CAP_PAST_THE_STEP() - oldCap == 37500000000
        && MV_STEP_REFUSAL_CAP_PAST_THE_STEP() <= ceiling,
        "a raise of 37,500 USDC refused under the ceiling, the step of 22,500 USDC passes");
}
