// The definitions of the MetaVifi custody gap spec, which imports this file.

// What the core holds against its books: its USDC and both venue watermarks.
definition MV_CUSTODY_HELD() returns mathint =
    ghostERC20Balances128[_MetaVifi.usdc()][_MetaVifi]
        + ghostMvAycMarked256[ghostMvVenueOne] + ghostMvAycMarked256[ghostMvVenueTwo];

// The books it owes: the float, the manager purse and the currency's USDC books.
definition MV_CUSTODY_BOOKED() returns mathint = ghostMvAU256 + ghostMvTU256 + MV_REGISTERED_USDC_BOOKS();

// The gap: what the books exceed the USDC and the watermarks by, else 0.
function mvCustodyGap() returns mathint {
    mathint held = MV_CUSTODY_HELD();
    mathint booked = MV_CUSTODY_BOOKED();
    return booked > held ? booked - held : 0;
}

// The scene's start and the venue registry's own invariants. A gap may stand before the call.
function setupMvCustodyGap(env e) {
    SETUP_MV(e, e);
    requireInvariant listVenuesAreListed(e);
    requireInvariant listedVenueInList(e);
    requireInvariant unlistedVenueHasNoWatermark(e);
    requireInvariant venueListUnique(e);
}

// A moved call count is one paid pull, since a refused pull reverts its record.
function mvEveryPullPaidItsAsk(uint256 callsA, uint256 callsB) returns bool {
    return (_AycVenueA.withdrawCalls() == callsA || _AycVenueA.lastDelivered() == _AycVenueA.lastAsked())
        && (_AycVenueB.withdrawCalls() == callsB || _AycVenueB.lastDelivered() == _AycVenueB.lastAsked());
}

// Each stand-in's value as it answers now, 0 where it refuses.
function mvAnsweredValueA() returns mathint {
    uint256 s = _AycVenueA.stateCount();
    return _AycVenueA.refusesValuationAt(s) ? 0 : to_mathint(_AycVenueA.valuationAt(s));
}

function mvAnsweredValueB() returns mathint {
    uint256 s = _AycVenueB.stateCount();
    return _AycVenueB.refusesValuationAt(s) ? 0 : to_mathint(_AycVenueB.valuationAt(s));
}

// A listed venue's value above its watermark: the gain no mark has booked yet.
// The listed flag is the mirror the registry invariants bind; a direct storage read here would run no hook.
function mvUnbookedGain(address venue) returns mathint {
    mathint value = venue == _AycVenueA ? mvAnsweredValueA() : mvAnsweredValueB();
    mathint marked = ghostMvAycMarked256[venue];
    return ghostMvAycListed[venue] && value > marked ? value - marked : 0;
}

// The vault's claim (WaterfallLib._vaultClaim): the free float, then a live currency's hub, vault fee and headroom.
function mvVaultClaim() returns mathint {
    mathint free = ghostMvAU256 - ghostMvAResU256;
    mathint supply = ghostERC20TotalSupply256[ghostMvOneCurrencyRt] / USDC_TO_WAD_MV_CVL();
    bool live = ghostMvCurrencyIdsLength > 0 && !ghostMvOneCurrencyTerminated;
    return live ? free + ghostMvOneCurrencyHU256 + ghostMvOneCurrencyQU256 + ghostMvOneCurrencySU256 - supply : free;
}
