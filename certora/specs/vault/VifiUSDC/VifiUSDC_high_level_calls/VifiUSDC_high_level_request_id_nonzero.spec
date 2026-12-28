// The id a redemption request hands back, and what a claim takes off the vault's debt. Own file: by topic only.

import "../VifiUSDC_state/VifiUSDC_valid_state.spec";
import "../setup/core/VifiUSDC_solo.spec";

// The scene's neighbour models, bound at every setup.
override function setupVifiUSDCModels() {
    setupVifiUSDCNeighbours();
}

// The keeper's mark moves the core's marks, which the core model redraws.
override function onMarkVifiKeeperCVL(env e) {
    mvMarkYieldEffectCVL();
}

// VU-HL-106: a redemption request's id is never zero.
rule hlVuARedemptionRequestsIdIsNeverZero(env e, uint256 shares, address controller, address owner) {
    setupVifiUSDCValidState(e);

    uint256 requestId = requestRedeem(e, shares, controller, owner);

    assert(requestId >= 1, "a request's id is at least the first epoch");
}

// VU-RC-93: a redemption request can complete and hand back its id.
rule rcVuARedemptionRequestCanHandBackItsId(env e, uint256 shares, address controller, address owner) {
    setupVifiUSDCValidState(e);

    uint256 requestId = requestRedeem(e, shares, controller, owner);

    satisfy(requestId >= 1, "a request completes and hands back its id");
}

// --- high_level ---

// VU-HL-87: a claim lowers the debt by what it books plus any unpaid rest it closes.
// NOTE: Checked where the controller's cursor sits on its head request, so the claim discharges nothing else.
// UNSAFE: a claim that first clears an older dust request is not checked
rule hlVuAClaimLowersTheObligationByItsDeliveryAndTheRemainderItCloses(env e, bool viaRedeem, uint256 amount,
    address receiver, address controller)
{
    setupVifiUSDCValidState(e);

    uint64 ep;
    bool found;
    ep, found = peekHeadExt(e, controller);
    uint256 head = require_uint256(ghostVuClaimHead256[controller]);
    bool atCursor = ghostVuControllerEpochsElements[controller][head] == to_mathint(ep);
    mathint obligationBefore = ghostVuOutstandingObligation256;
    mathint deliveredBefore = ghostVuEpochDelivered256[ep];
    bool openBefore = ghostVuEpochClaimedShares256[ep] != ghostVuEpochSharesRequested256[ep];

    if (viaRedeem) {
        redeem(e, amount, receiver, controller);
    } else {
        withdraw(e, amount, receiver, controller);
    }

    mathint delivered = ghostVuEpochDelivered256[ep] - deliveredBefore;
    bool closes = openBefore && ghostVuEpochClaimedShares256[ep] == ghostVuEpochSharesRequested256[ep];
    mathint remainder = closes ? ghostVuEpochObligation256[ep] - ghostVuEpochDelivered256[ep] : 0;
    assert(found && atCursor => obligationBefore - ghostVuOutstandingObligation256 == delivered + remainder,
        "a claim lowers the obligation by its delivery and the remainder it closes");
}
