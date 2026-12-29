// What the last claim of an epoch leaves undelivered, from one real start. Own file: its rule is expected to fail.

import "../VifiUSDC_state/VifiUSDC_valid_state.spec";
import "../setup/high_level/VifiUSDC_epoch_remainder_point_definitions.spec";

// The scene's neighbour models, bound at every setup.
override function setupVifiUSDCModels() {
    setupVifiUSDCNeighbours();
}

// --- high_level ---

// VU-HL-55c: from one real start, an epoch closes only once all its funding is delivered.
// UNSAFE: one epoch of two equal requests, closed by the second holder's whole claim; we lose other starts
rule hlVuAClosedEpochHasDeliveredAllItWasFundedFromOneStart(env e, address first) {
    SETUP_VU(e, e);
    setupVuEpochRemainder(e, first);
    bool openBefore = ghostVuEpochClaimedShares256[1] != ghostVuEpochSharesRequested256[1];

    redeem(e, require_uint256(VU_REMAINDER_SHARES()), e.msg.sender, e.msg.sender);

    bool closes = openBefore && ghostVuEpochClaimedShares256[1] == ghostVuEpochSharesRequested256[1];
    assert(closes => ghostVuEpochDelivered256[1] == ghostVuEpochPaid256[1],
        "an epoch closes only once its claimants have been delivered all it was funded");
}

// --- reachability ---

// VU-RC-133: the second of two equal claims can close an epoch one raw USDC unit short.
// UNSAFE: one epoch of two equal requests, closed by the second holder's whole claim; we lose other starts
rule rcVuTheSecondOfTwoEqualClaimsCanCloseAnEpochOneUnitShort(env e, address first) {
    SETUP_VU(e, e);
    setupVuEpochRemainder(e, first);
    bool openBefore = ghostVuEpochClaimedShares256[1] != ghostVuEpochSharesRequested256[1];

    uint256 assets = redeem(e, require_uint256(VU_REMAINDER_SHARES()), e.msg.sender, e.msg.sender);

    bool closes = openBefore && ghostVuEpochClaimedShares256[1] == ghostVuEpochSharesRequested256[1];
    satisfy(closes && ghostVuEpochPaid256[1] == ghostVuEpochDelivered256[1] + 1
        && to_mathint(assets) == VU_REMAINDER_CLAIM()
        && ghostERC20Balances128[_VifiUSDC.asset()][e.msg.sender] == VU_REMAINDER_CLAIM()
        && ghostVuOutstandingObligation256 == 0 && ghostMvCvlAU256 == 1 && ghostMvCvlAResU256 == 0,
        "both holders are paid 995.105750 USDC and the last of the 1,990.211501 USDC goes back to the float");
}
