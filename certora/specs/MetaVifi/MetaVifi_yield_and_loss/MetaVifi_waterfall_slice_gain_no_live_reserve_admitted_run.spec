// Entry file for the no-live gain rule past the reserve, the slice's start, venue and books. Own file: those premises.

import "MetaVifi_waterfall_slice_gain_no_live_reserve.spec";
import "../setup/waterfall/MetaVifi_waterfall_slice_gain_no_live_admitted_definitions.spec";
import "../setup/waterfall/MetaVifi_waterfall_slice_admitted_start_definitions.spec";

// The balance read word for word, after the slice's start: the mark's one token read, of the core's USDC, comes
// before it writes any book.
override function wfTokenBalanceCVL(address token, address account) returns uint256 {
    requireWfStartAsHeld(token);
    return ghostWfTokenBalance[token][account];
}

// The trust test word for word, after the venue's price age and gas caps as listAdapter admits them and the idle
// float plus its value within the supply. The rule reads it once, before the mark, for venueAt(0): listed.
override function wfGainReadTrusted(env e, address venue) returns bool {
    requireWfGainVenueAsAdmitted(venue);
    requireWfGainBooksWithinSupply(e, venue);
    mathint t = ghostWfVenuePriceTime[venue];
    return t <= e.block.timestamp && e.block.timestamp - t <= ghostWfGainMaxAge[venue];
}

// NOTE: The rule as written, over the setup above.
use rule utMvAMarkWithNoLiveCurrencyBooksAGainItReadsPastTheReserve;
