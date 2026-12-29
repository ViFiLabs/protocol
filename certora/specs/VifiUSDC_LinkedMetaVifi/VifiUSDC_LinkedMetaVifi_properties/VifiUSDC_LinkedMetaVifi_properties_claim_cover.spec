// With a loss unrecorded, no redemption or unit of rounding empties another's claim; some can stay. Own file: its own definitions.

import "../VifiUSDC_LinkedMetaVifi_valid_state/VifiUSDC_LinkedMetaVifi_valid_state.spec";
import "../setup/VifiUSDC_LinkedMetaVifi_properties_claim_cover_definitions.spec";

// A claim under an unmarked loss against every other claimant's claim, the core's own drawFloat paying it through the
// two stand-in venues.

// SAFE: each stand-in's row moves through a claim as the core's read of it does, save a pull emptying a silent venue
override function libWaterfallVenueValueKeyedCVL() returns uint256 {
    // a sum past 256 bits is the library's own checked-addition revert
    return require_uint256(_AycVenueA.valuationAt(_AycVenueA.stateCount())
        + _AycVenueB.valuationAt(_AycVenueB.stateCount()));
}

// --- high_level ---

// UM-HL-13: with the vault funded and a loss unrecorded, a redemption never empties another user's claim.
// NOTE: The protocol's own code pays the claim; venues round freely and keep their own books.
rule hlUmAClaimUnderAnUnmarkedLossNeverShutsOtherClaimantsOut(env e, uint256 shares, address receiver,
    address controller, address other, uint64 ep)
{
    setupVifiUSDCLinkedMetaVifiValidState(e);
    requireVifiUSDCInvariants(e);
    requireInvariant controllerRequestAtMostTheBatch(e);
    require(other != controller, "SCOPE: the claim is about a controller other than the one redeeming");
    require(umClaimCoverLossUnmarked(e), "SCOPE: a loss awaits its mark; with none, no claim can break the cover");
    require(umClaimCoverVenuesValueFallsByWhatTheyConsume(),
        "UNSAFE: a venue's value falls by what it consumes, unproven past the adapter scenes (EA-HL-09, SA-HL-09)");
    uint256 callsA = _AycVenueA.withdrawCalls();
    uint256 callsB = _AycVenueB.withdrawCalls();

    bool coversBefore = umClaimCoverHolds(e);
    uint256 otherBefore = _VifiUSDC.claimableExt(e, ep, other);

    _VifiUSDC.redeem(e, shares, receiver, controller);
    require(umClaimCoverPulledVenuesPaidWhatTheyWereAsked(callsA, callsB),
        "UNSAFE: a pulled venue pays what it was asked, unproven past the adapter scenes (EA-HL-08, SA-HL-08)");

    assert(coversBefore && otherBefore > 0 => _VifiUSDC.claimableExt(e, ep, other) > 0,
        "one claimant's redemption never leaves another claimant with nothing to claim");
}

// UM-HL-14: in one chosen state, one unit lost to venue rounding never empties another user's claim.
// NOTE: Only there: cash exactly covers the reserved payouts, no idle USDC, one venue rounds one smallest unit.
rule hlUmAClaimAtOneRawUnitOfFrictionNeverShutsOtherClaimantsOut(env e, uint256 shares, address receiver,
    address controller, address other, uint64 ep)
{
    setupVifiUSDCLinkedMetaVifiValidState(e);
    requireVifiUSDCInvariants(e);
    requireInvariant controllerRequestAtMostTheBatch(e);
    require(other != controller, "SCOPE: the claim is about a controller other than the one redeeming");
    require(umClaimCoverLossUnmarked(e), "SCOPE: a loss awaits its mark; with none, no claim can break the cover");
    require(umClaimCoverVenuesValueFallsByWhatTheyConsume(),
        "UNSAFE: a venue's value falls by what it consumes, unproven past the adapter scenes (EA-HL-09, SA-HL-09)");
    require(_MetaVifi.maxDraw(e) == _MetaVifi.aResU(e), "SCOPE: the cover is zero, the float exactly drawable");
    address usdc = _VifiUSDC.asset();
    require(ghostERC20Balances128[usdc][_MetaVifi] == 0, "SCOPE: no idle USDC, so the claim pulls a venue");
    require(umClaimCoverOneUnitOfFriction(), "SCOPE: the first venue rounds one raw unit, the second rounds nothing");
    uint256 callsA = _AycVenueA.withdrawCalls();
    uint256 callsB = _AycVenueB.withdrawCalls();

    bool coversBefore = umClaimCoverHolds(e);
    uint256 otherBefore = _VifiUSDC.claimableExt(e, ep, other);

    _VifiUSDC.redeem(e, shares, receiver, controller);
    require(umClaimCoverPulledVenuesPaidWhatTheyWereAsked(callsA, callsB),
        "UNSAFE: a pulled venue pays what it was asked, unproven past the adapter scenes (EA-HL-08, SA-HL-08)");

    assert(coversBefore && otherBefore > 0 => _VifiUSDC.claimableExt(e, ep, other) > 0,
        "one unit of venue rounding never leaves another claimant with nothing to claim");
}

// --- reachability ---

// UM-RC-15: with a loss unrecorded, a redemption can leave another user something to claim.
// NOTE: Only with the vault funded at the start.
rule rcUmAClaimUnderAnUnmarkedLossCanLeaveAnotherClaimantAClaim(env e, uint256 shares, address receiver,
    address controller, address other, uint64 ep)
{
    setupVifiUSDCLinkedMetaVifiValidState(e);
    requireVifiUSDCInvariants(e);
    requireInvariant controllerRequestAtMostTheBatch(e);
    require(other != controller, "SCOPE: the claim is about a controller other than the one redeeming");
    require(umClaimCoverLossUnmarked(e), "SCOPE: a loss awaits its mark");
    require(umClaimCoverVenuesValueFallsByWhatTheyConsume(),
        "SCOPE: a venue's value falls by what it consumes, as the adapters' own rules show");
    uint256 callsA = _AycVenueA.withdrawCalls();
    uint256 callsB = _AycVenueB.withdrawCalls();

    bool coversBefore = umClaimCoverHolds(e);
    uint256 otherBefore = _VifiUSDC.claimableExt(e, ep, other);

    _VifiUSDC.redeem(e, shares, receiver, controller);
    require(umClaimCoverPulledVenuesPaidWhatTheyWereAsked(callsA, callsB),
        "SCOPE: a pulled venue pays what it was asked, as the adapters' own rules show");

    satisfy(coversBefore && otherBefore > 0 && _VifiUSDC.claimableExt(e, ep, other) > 0,
        "a redemption returns before the mark and another controller is still owed its share");
}
