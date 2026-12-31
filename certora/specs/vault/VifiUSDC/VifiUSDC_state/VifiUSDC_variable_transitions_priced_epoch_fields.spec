// A priced epoch keeps its batch and its two times over every call, with its reach. Own file: by topic only.

import "VifiUSDC_valid_state.spec";
import "../setup/core/VifiUSDC_solo.spec";

// The scene's neighbour models, bound at every setup.
override function setupVifiUSDCModels() {
    setupVifiUSDCNeighbours();
}

// The keeper's mark moves the core's marks, which the core model redraws.
override function onMarkVifiKeeperCVL(env e) {
    mvMarkYieldEffectCVL();
}

// --- variable_transitions ---

// VU-VT-29: outside an upgrade, a priced epoch keeps its batch, cutoff time and eligible time, whatever is called.
rule vtVuAPricedEpochKeepsItsBatchAndItsTwoTimes(env e, method f, calldataarg args, uint64 ep)
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } {
    env eFunc;
    SETUP_VU(e, eFunc);
    requireInvariant pricedEpochIsBeforeTheOpenEpoch(e);

    bool pricedBefore = ghostVuEpochFulfilled[ep];
    mathint batchBefore = ghostVuEpochSharesRequested256[ep];
    mathint cutoffBefore = ghostVuEpochCutoffTime64[ep];
    mathint eligibleBefore = ghostVuEpochEligibleTime64[ep];

    f(eFunc, args);

    assert(pricedBefore => ghostVuEpochSharesRequested256[ep] == batchBefore, "a priced epoch's batch stays");
    assert(pricedBefore => ghostVuEpochCutoffTime64[ep] == cutoffBefore
        && ghostVuEpochEligibleTime64[ep] == eligibleBefore, "a priced epoch's two times stay");
}

// --- reachability ---

// VU-RC-92: a redemption request can land in the open epoch while an earlier epoch is priced.
rule rcVuARequestCanLandWhileAnEarlierEpochStandsPriced(env e, uint256 shares, address controller, address owner,
    uint64 ep)
{
    setupVifiUSDCValidState(e);
    bool pricedBefore = ghostVuEpochFulfilled[ep];

    uint256 requestId = requestRedeem(e, shares, controller, owner);

    satisfy(pricedBefore && to_mathint(requestId) > to_mathint(ep), "a request lands after an earlier epoch is priced");
}
