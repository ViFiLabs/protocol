// The definitions of the MetaVifi custody exact-ask spec, which imports this file.

// The four payer functions, each paying out through one AycLib.fund call.
definition PAYER_FUNCTION_MV(method f) returns bool =
    f.selector == sig:claimFiat(bytes32, uint256).selector
    || f.selector == sig:claimRent(bytes32, address).selector
    || f.selector == sig:collectManagerFee(address, uint256).selector
    || f.selector == sig:drawFloat(uint256).selector;

// The custody slack, as custodySlackNonNegative states it.
function custodySlackHolds() returns bool {
    return ghostERC20Balances128[_MetaVifi.usdc()][_MetaVifi]
        + ghostMvAycMarked256[ghostMvVenueOne] + ghostMvAycMarked256[ghostMvVenueTwo]
        >= ghostMvAU256 + ghostMvTU256 + MV_REGISTERED_USDC_BOOKS();
}

// The invariant's step hypothesis and its preserved block.
function setupCustodySlackStep(env e, env eFunc) {
    SETUP_MV(e, eFunc);
    requireInvariant listVenuesAreListed(e);
    requireInvariant listedVenueInList(e);
    requireInvariant unlistedVenueHasNoWatermark(e);
    requireInvariant venueListUnique(e);
    requireInvariant custodySlackNonNegative(e);
}

// A moved call count is one paid pull, since a refused pull reverts its record.
function paidExactlyItsAsk(uint256 callsA, uint256 callsB) returns bool {
    return (_AycVenueA.withdrawCalls() == callsA || _AycVenueA.lastDelivered() == _AycVenueA.lastAsked())
        && (_AycVenueB.withdrawCalls() == callsB || _AycVenueB.lastDelivered() == _AycVenueB.lastAsked());
}

// The larger of two values.
function maxOfTwo(mathint x, mathint y) returns mathint {
    return x > y ? x : y;
}

// A write-off: a pulled venue's watermark zeroed above its consumption and ask.
function watermarkWrittenOff(mathint markedBefore, uint256 consumed, bool called, mathint markedAfter, uint256 asked)
    returns bool {
    return called && markedAfter == 0 && markedBefore > maxOfTwo(consumed, asked);
}
