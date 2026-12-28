// The helper functions of the VifiUSDC LinkedMetaVifi claim-cover spec, which imports this file: the core's cover of
// the vault's reservation, its unmarked loss, and the two stand-in venues' withdrawal accounting.

// The core's drawable float covers the vault's reservation: maxDraw() at or above aResU.
function umClaimCoverHolds(env e) returns bool {
    return _MetaVifi.maxDraw(e) >= _MetaVifi.aResU(e);
}

// A loss awaits its mark: the core reports its residual as not yet zero (vaultLiquidity's third answer).
function umClaimCoverLossUnmarked(env e) returns bool {
    uint256 reserved;
    uint256 backing;
    bool lossMarked;
    reserved, backing, lossMarked = _MetaVifi.vaultLiquidity(e);
    return !lossMarked;
}

// A venue's valuation after a withdrawal, as the adapters compute consumed: the one before less what it consumed, or
// at least the one before when it consumed nothing.
function umClaimCoverValueAfterAWithdrawal(mathint before, mathint after, mathint consumed) returns bool {
    return consumed > 0 ? after + consumed == before : after >= before;
}

// Each stand-in venue's valuation after a withdrawal at its present state, read against the one before it.
function umClaimCoverVenuesValueFallsByWhatTheyConsume() returns bool {
    mathint sA = _AycVenueA.stateCount();
    mathint sB = _AycVenueB.stateCount();
    return sA < max_uint256 && sB < max_uint256
        && umClaimCoverValueAfterAWithdrawal(_AycVenueA.valuationAt(require_uint256(sA)),
            _AycVenueA.valuationAt(require_uint256(sA + 1)), _AycVenueA.consumedAt(require_uint256(sA)))
        && umClaimCoverValueAfterAWithdrawal(_AycVenueB.valuationAt(require_uint256(sB)),
            _AycVenueB.valuationAt(require_uint256(sB + 1)), _AycVenueB.consumedAt(require_uint256(sB)));
}

// Each stand-in venue whose withdrawal count moved since the counts given delivered exactly its last ask.
function umClaimCoverPulledVenuesPaidWhatTheyWereAsked(uint256 callsA, uint256 callsB) returns bool {
    return (_AycVenueA.withdrawCalls() == callsA || _AycVenueA.lastDelivered() == _AycVenueA.lastAsked())
        && (_AycVenueB.withdrawCalls() == callsB || _AycVenueB.lastDelivered() == _AycVenueB.lastAsked());
}

// The point's venues: the first rounds one raw unit at its present state, the second rounds nothing.
function umClaimCoverOneUnitOfFriction() returns bool {
    uint256 sA = _AycVenueA.stateCount();
    uint256 sB = _AycVenueB.stateCount();
    return to_mathint(_AycVenueA.consumedAt(sA)) == _AycVenueA.deliveredAt(sA) + 1
        && _AycVenueB.consumedAt(sB) == _AycVenueB.deliveredAt(sB);
}
