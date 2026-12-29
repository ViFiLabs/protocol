// Withdrawals claim their share rounded up, redemptions floored, each within the funded share left. Own file: its own definitions.

import "../VifiUSDC_state/VifiUSDC_valid_state.spec";
import "../setup/core/VifiUSDC_solo.spec";
import "../setup/pricing/VifiUSDC_pricing_parity_split_definitions.spec";
import "../setup/pricing/VifiUSDC_pricing_parity_funded_share_definitions.spec";

// The pricing parity rules' two claim functions again, each bounded by the funded share left, the head walk free.

// The scene's neighbour models, bound at every setup.
override function setupVifiUSDCModels() {
    setupVifiUSDCNeighbours();
}

// SCOPE: on this conf the keeper's mark books nothing, so each function prices on the NAV read before it.
override function onMarkVifiKeeperCVL(env e) {
}

// --- high_level ---

// VU-HL-100g: a withdrawal claims its assets' rounded-up shares, never more than the funded share left.
// NOTE: The head walk is free; the share left is the head epoch's own books before the call, which the walk keeps.
rule hlVuAWithdrawalClaimsWithinTheFundedShareLeft(env e, uint256 assets, address receiver, address controller) {
    setupVifiUSDCValidState(e);
    uint64 ep;
    bool found;
    ep, found = peekHeadExt(e, controller);
    mathint o = ghostVuEpochObligation256[ep];
    mathint r = ghostVuEpochSharesRequested256[ep];
    mathint left = VU_PP_FUNDED_SHARE_LEFT(ep, controller);

    uint256 shares = withdraw(e, assets, receiver, controller);

    assert(found && to_mathint(shares) == mulDivRoundingCVL(assets, r, o, true) && to_mathint(shares) <= left,
        "the withdrawal claims the rounded-up share of its assets in its head epoch, within the funded share left");
}

// VU-HL-100i: a withdrawal keeps its epoch's price and raises the controller's claim by its shares.
// NOTE: The head walk is free; the epoch is the one the walk names before the call.
rule hlVuAWithdrawalKeepsItsEpochPriceAndRaisesTheClaimByItsShares(env e, uint256 assets, address receiver,
    address controller) {
    setupVifiUSDCValidState(e);
    uint64 ep;
    bool found;
    ep, found = peekHeadExt(e, controller);
    mathint o = ghostVuEpochObligation256[ep];
    mathint r = ghostVuEpochSharesRequested256[ep];
    mathint claimedBefore = ghostVuClaimed256[ep][controller];

    uint256 shares = withdraw(e, assets, receiver, controller);

    assert(ghostVuEpochObligation256[ep] == o && ghostVuEpochSharesRequested256[ep] == r
        && ghostVuClaimed256[ep][controller] == claimedBefore + shares,
        "the epoch's price stays and the controller's claim rises by the shares");
}

// VU-HL-100h: a redemption reports its floored share of the epoch's obligation, within the funded share left.
// NOTE: The head walk is free; the share left is the head epoch's own books before the call, which the walk keeps.
rule hlVuARedemptionPaysWithinTheFundedShareLeft(env e, uint256 shares, address receiver, address controller) {
    setupVifiUSDCValidState(e);
    uint64 ep;
    bool found;
    ep, found = peekHeadExt(e, controller);
    mathint o = ghostVuEpochObligation256[ep];
    mathint r = ghostVuEpochSharesRequested256[ep];
    mathint left = VU_PP_FUNDED_SHARE_LEFT(ep, controller);

    uint256 paid = redeem(e, shares, receiver, controller);

    assert(found && to_mathint(shares) <= left && to_mathint(paid) == mulDivRoundingCVL(shares, o, r, false),
        "the redemption pays the floored share of its head epoch's obligation, within the funded share left");
}
