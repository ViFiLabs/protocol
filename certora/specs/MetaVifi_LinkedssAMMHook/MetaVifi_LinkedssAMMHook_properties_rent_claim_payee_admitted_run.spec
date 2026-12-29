// Entry file for the rent claim's payee rule, from a pool and venues as the code leaves them. Own file: its own start.

import "MetaVifi_LinkedssAMMHook_properties.spec";
import "setup/MetaVifi_LinkedssAMMHook_admitted_start_definitions.spec";
import "../MetaVifi/setup/venues/MetaVifi_venue_gas_caps_admitted_definitions.spec";

// The venues' value as the loss check reads it: one figure for the rule, which reads it once, before any venue pays.
persistent ghost uint256 ghostMsRentClaimVenueValue256;

override function libWaterfallVenueValueCVL() returns uint256 {
    return ghostMsRentClaimVenueValue256;
}

// A venue on the core's list, which holds at most two.
definition MS_VENUE_IN_LIST(address venue) returns bool =
    (ghostMvAycVenuesLength > 0 && ghostMvAycVenuesElements[0] == venue)
    || (ghostMvAycVenuesLength > 1 && ghostMvAycVenuesElements[1] == venue);

// AycLib._valuationState for one venue, from the answers it gives at the start: its value while its price is fresh, no
// more than its watermark once its cap is zero; else 0 where it reports no principal, and its watermark otherwise.
function msVenueWorth(env e, address venue, bool answers, uint256 live, uint256 time, bool empty) returns mathint {
    mathint marked = ghostMvAycMarked256[venue];
    if (answers && time <= e.block.timestamp && e.block.timestamp - time <= ghostMvAycParamsMaxAge256[venue]) {
        if (ghostMvAycParamsExposureCap256[venue] == 0 && live > marked) {
            return marked;
        }
        return live;
    }
    if (empty) {
        return 0;
    }
    return marked;
}

function msVenueAWorth(env e) returns mathint {
    uint256 s = _AycVenueA.stateCount();
    bool answers = !_AycVenueA.refusesValuationAt(s) && !_AycVenueA.refusesPriceUpdatedAtAt(s);
    bool empty = !_AycVenueA.refusesPrincipalAt(s) && _AycVenueA.principalAt(s) == 0;
    return msVenueWorth(e, _AycVenueA, answers, _AycVenueA.valuationAt(s), _AycVenueA.priceUpdatedAtAt(s), empty);
}

function msVenueBWorth(env e) returns mathint {
    uint256 s = _AycVenueB.stateCount();
    bool answers = !_AycVenueB.refusesValuationAt(s) && !_AycVenueB.refusesPriceUpdatedAtAt(s);
    bool empty = !_AycVenueB.refusesPrincipalAt(s) && _AycVenueB.principalAt(s) == 0;
    return msVenueWorth(e, _AycVenueB, answers, _AycVenueB.valuationAt(s), _AycVenueB.priceUpdatedAtAt(s), empty);
}

// The venues' value is what the code adds up over the list. A sum past 2^256 reverts in the code, so no start has one.
function requireMsVenueValueAsTheCodeReadsIt(env e) {
    mathint worthA = msVenueAWorth(e);
    mathint worthB = msVenueBWorth(e);
    require(ghostMvAycVenuesLength == 2 => ghostMvAycVenuesElements[0] != ghostMvAycVenuesElements[1],
        "PROVED: venueListUnique (MetaVifi)");
    require(to_mathint(ghostMsRentClaimVenueValue256)
        == (MS_VENUE_IN_LIST(_AycVenueA) ? worthA : 0) + (MS_VENUE_IN_LIST(_AycVenueB) ? worthB : 0),
        "SAFE: AycLib.value adds up the listed venues' answers, each read as AycLib._valuationState reads it");
    if (MS_VENUE_IN_LIST(_AycVenueA)) {
        requireMvVenueGasCapsAsListed(_AycVenueA);
    }
    if (MS_VENUE_IN_LIST(_AycVenueB)) {
        requireMvVenueGasCapsAsListed(_AycVenueB);
    }
}

// The pool's reserves go with its shares. The first deposit mints D shares, D is at most both scaled reserves, and no
// later call lowers D per share but by rounding, for which twice the reserves leaves room.
function requireMsReservesMatchTheShares() {
    require(ghostSsTotalShares256 == 0 => ghostSsReserveZero128 == 0,
        "PROVED: poolWithoutSharesHoldsNoCurrencyZero (ssAMMHook)");
    require(ghostSsTotalShares256 == 0 => ghostSsReserveOne128 == 0,
        "PROVED: poolWithoutSharesHoldsNoCurrencyOne (ssAMMHook)");
    require(ghostSsTotalShares256 != 0 => ghostSsReserveZero128 != 0,
        "PROVED: poolWithSharesHoldsSomeCurrencyZero (ssAMMHook)");
    require(ghostSsTotalShares256 != 0 => ghostSsReserveOne128 != 0,
        "PROVED: poolWithSharesHoldsSomeCurrencyOne (ssAMMHook)");
    require(ghostSsTotalShares256 == 0 => ghostSsTotalPending256 == 0,
        "PROVED: poolWithoutSharesHasNoPendingShares (ssAMMHook)");
    require(ghostSsTotalShares256 + ghostSsTotalPending256
        <= 2 * (ghostSsReserveZero128 * ghostSsWadScaleZero64 + ghostSsReserveOne128 * ghostSsWadScaleOne64),
        "SAFE: the hook mints shares by D, and D is at most the scaled reserves' sum (ssAMMHook._getAmountIn)");
}

// A terminated currency's books as TerminationLib.terminate leaves them.
function requireMsClosedBooksAsTerminateLeavesThem() {
    require(ghostMvOneCurrencyTerminated
        => ghostMvOneCurrencyHU256 == 0 && ghostMvOneCurrencyQU256 == 0 && ghostMvOneCurrencyZR256 == 0,
        "SAFE: terminate sets the hub, the vault fees and the parked redemption book to zero, and no later call adds");
    require(ghostMvOneCurrencyTerminated <=> ghostMvOneCurrencyLockedD256 != 0,
        "SAFE: terminate locks a nonzero rate as it closes the currency, and nothing else writes one");
}

// The scene's valid-state setup word for word, then the pools as the factory builds them, the reserves that go with
// the shares, the venues' value as the code reads it and a closed currency's books.
override function setupMetaVifiLinkedssAMMHookValidState(env e) {
    setupMetaVifiLinkedssAMMHook(e);
    requireMetaVifiLinkedssAMMHookInvariants(e);
    requireMetaVifiLinkedssAMMHookAdmittedStart();
    requireMsReservesMatchTheShares();
    requireMsVenueValueAsTheCodeReadsIt(e);
    requireMsClosedBooksAsTerminateLeavesThem();
}

// NOTE: The rule as written, over the setup above. The loss check counts the listed venues at the value they report.
use rule hlMsARentClaimPaysItsHolderWhatItReturns;
