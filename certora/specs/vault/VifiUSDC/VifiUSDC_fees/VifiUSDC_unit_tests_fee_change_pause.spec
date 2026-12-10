// Whether a fee change under the protocol pause funds no epoch. Own file: by topic only.

import "../VifiUSDC_state/VifiUSDC_valid_state.spec";
import "../setup/core/VifiUSDC_solo.spec";
import "../setup/core/VifiUSDC_reverts_definitions.spec";

// The scene's neighbour models, bound at every setup.
override function setupVifiUSDCModels() {
    setupVifiUSDCNeighbours();
}

// --- unit_tests ---

// VU-UT-49: under the protocol pause, a fee change funds no epoch and leaves the settlement epoch where it is.
// NOTE: Funding reserves the core's float for the priced epoch and can move the claim order the pause holds still.
rule utVuAFeeChangeUnderThePauseFundsNoEpoch(env e, uint16 entry, uint16 exit, uint16 mgmt, uint16 perf) {
    setupVifiUSDCValidState(e);
    require(VU_PROTOCOL_PAUSED(e), "SCOPE: the protocol pause holds");

    uint64 settlement = require_uint64(ghostVuSettlementEpoch64);
    require(!ghostVuEpochFulfilled[settlement]
        || ghostVuEpochPaid256[settlement] < ghostVuEpochObligation256[settlement],
        "SAFE: _fund moves the settlement epoch past an epoch in the same call that pays it whole");
    mathint paidBefore = ghostVuEpochPaid256[settlement];

    setFees(e, entry, exit, mgmt, perf);

    assert(ghostVuEpochPaid256[settlement] == paidBefore && ghostVuSettlementEpoch64 == to_mathint(settlement),
        "a fee change under the pause pays no epoch and keeps the settlement epoch");
}
