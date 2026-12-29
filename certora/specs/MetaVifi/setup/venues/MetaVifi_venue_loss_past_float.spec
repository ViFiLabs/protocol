// The venue loss of a call's pulls, and the part of it the free float does not cover. Own file: only the
// *_venue_loss_restatements.spec files import it, inside a core scene with the two venue stand-ins
// (ghostMvAU256, ghostMvAResU256 of MetaVifi_storage.spec).

using AycVenueStandIn as _MvVlVenueA;
using AycVenueStandInB as _MvVlVenueB;

// AycLib._tryVenue charges a paid pull its consumption above the pull, consumed - pull, else 0, and fund returns
// the sum as the friction MetaVifi._bookFriction books: the free float first, then the live currencies' hub, vault
// fee book and escrow through WaterfallLib.absorbFriction. A stand-in's withdrawExact reads its consumption from
// consumedAt[s] and then writes the pull to lastAsked, so the pair below adds one pull's charge. A refused pull
// reverts inside the venue, and these ghosts, not persistent, revert with it. fund's full-pull fallback, which it
// charges nothing, follows only a WithdrawFrictionExceeded refusal, which the stand-ins never give.

// The consumption each stand-in last read.
ghost mathint ghostMvVenueLossReadA;
ghost mathint ghostMvVenueLossReadB;

// The call's venue loss: the sum of its paid pulls' charges.
ghost mathint ghostMvVenueLoss;

// The free float at the call's last pull: fund writes no float, so it is the float _bookFriction then reads.
ghost mathint ghostMvVenueLossFree;

hook Sload uint256 consumed _MvVlVenueA.consumedAt[KEY uint256 s] {
    ghostMvVenueLossReadA = consumed;
}

hook Sload uint256 consumed _MvVlVenueB.consumedAt[KEY uint256 s] {
    ghostMvVenueLossReadB = consumed;
}

hook Sstore _MvVlVenueA.lastAsked uint256 asked {
    ghostMvVenueLoss = ghostMvVenueLoss
        + (ghostMvVenueLossReadA > to_mathint(asked) ? ghostMvVenueLossReadA - asked : 0);
    ghostMvVenueLossFree = ghostMvAU256 > ghostMvAResU256 ? ghostMvAU256 - ghostMvAResU256 : 0;
}

hook Sstore _MvVlVenueB.lastAsked uint256 asked {
    ghostMvVenueLoss = ghostMvVenueLoss
        + (ghostMvVenueLossReadB > to_mathint(asked) ? ghostMvVenueLossReadB - asked : 0);
    ghostMvVenueLossFree = ghostMvAU256 > ghostMvAResU256 ? ghostMvAU256 - ghostMvAResU256 : 0;
}

// The part of the call's venue loss the free float does not cover: what the books may lose to it. One fund call
// per payout (contraction, claimFiat, claimRent each book one), so one float reading serves the whole loss.
definition MV_VENUE_LOSS_PAST_FLOAT() returns mathint =
    ghostMvVenueLoss > ghostMvVenueLossFree ? ghostMvVenueLoss - ghostMvVenueLossFree : 0;

// The record starts empty for the call under test.
function setupMvVenueLossRecord() {
    require(ghostMvVenueLoss == 0 && ghostMvVenueLossFree == 0, "SAFE: the call's venue loss record starts empty");
}
