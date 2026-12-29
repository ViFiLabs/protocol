// Its name sorts after the alias file's (MetaVifi_waterfall_slice_high_level_definitions), so the alias is seen here.

import "MetaVifi_waterfall_slice_high_level_definitions.spec";
import "MetaVifi_waterfall_slice_venues.spec";

methods {
    function _WaterfallMark.isTerminated(bytes32) external returns (bool) envfree;
}

// A venue's price age limit and exposure cap as the mark reads them; the harness has no getter for either.
persistent ghost mapping(address => uint256) ghostWfGainMaxAge;

persistent ghost mapping(address => uint256) ghostWfGainExposureCap;

hook Sload uint256 val _WaterfallMark.ayc.params[KEY address venue].maxAge {
    require(ghostWfGainMaxAge[venue] == val, "SAFE: binds the read to the venue's price age limit");
}

hook Sload uint256 val _WaterfallMark.ayc.params[KEY address venue].exposureCap {
    require(ghostWfGainExposureCap[venue] == val, "SAFE: binds the read to the venue's remaining exposure cap");
}

// A venue's read is trusted when it answers its value and its price time, and that time is no later than the call and
// within its age limit.
function wfGainReadTrusted(env e, address venue) returns bool {
    // valuationInUSDC() and priceUpdatedAt()
    bool answers = ghostWfVenueAnswers[venue][to_bytes4(0xd3f6ed0f)]
        && ghostWfVenueAnswers[venue][to_bytes4(0xb11c4eec)];
    mathint t = ghostWfVenuePriceTime[venue];
    return answers && t <= e.block.timestamp && e.block.timestamp - t <= ghostWfGainMaxAge[venue];
}

// A trusted venue's value as the mark reads it: a zero-cap venue's rise is held at its watermark.
function wfGainReadValue(address venue, mathint watermark) returns mathint {
    mathint live = ghostWfVenueValue[venue];
    return ghostWfGainExposureCap[venue] == 0 && live > watermark ? watermark : live;
}

// The escrows of each distinct id in the first three registry slots, each id counted once.
function mvWaterfallEscrows() returns mathint {
    uint256 n = _WaterfallMark.currencyCount();
    bytes32 c0 = _WaterfallMark.currencyAt(0);
    bytes32 c1 = _WaterfallMark.currencyAt(1);
    bytes32 c2 = _WaterfallMark.currencyAt(2);
    mathint s0 = n > 0 ? _WaterfallMark.escrowOf(c0) : 0;
    mathint s1 = (n > 1 && c1 != c0) ? _WaterfallMark.escrowOf(c1) : 0;
    mathint s2 = (n > 2 && c2 != c0 && c2 != c1) ? _WaterfallMark.escrowOf(c2) : 0;
    return s0 + s1 + s2;
}

// No live currency: at most three registered, and each of them terminated.
function mvWaterfallNoLiveCurrency() returns bool {
    uint256 n = _WaterfallMark.currencyCount();
    bool t0 = _WaterfallMark.isTerminated(_WaterfallMark.currencyAt(0));
    bool t1 = _WaterfallMark.isTerminated(_WaterfallMark.currencyAt(1));
    bool t2 = _WaterfallMark.isTerminated(_WaterfallMark.currencyAt(2));
    return n <= 3 && (n > 0 => t0) && (n > 1 => t1) && (n > 2 => t2);
}

// The first three registry slots hold distinct ids, as the core lists a currency.
function mvWaterfallIdsDistinct() returns bool {
    uint256 n = _WaterfallMark.currencyCount();
    bytes32 c0 = _WaterfallMark.currencyAt(0);
    bytes32 c1 = _WaterfallMark.currencyAt(1);
    bytes32 c2 = _WaterfallMark.currencyAt(2);
    return (n <= 1 || c0 != c1) && (n <= 2 || (c2 != c0 && c2 != c1));
}

// The escrows as the mark's claims sum them (WaterfallLib._escrowTotal): the four books of each of the first three
// registry slots, a terminated currency's too, which is each listed currency once when the ids are distinct.
function mvWaterfallBookedEscrows() returns mathint {
    uint256 n = _WaterfallMark.currencyCount();
    bytes32 c0 = _WaterfallMark.currencyAt(0);
    bytes32 c1 = _WaterfallMark.currencyAt(1);
    bytes32 c2 = _WaterfallMark.currencyAt(2);
    mathint b0 = n > 0 ? mvWaterfallBooksOf(c0) : 0;
    mathint b1 = n > 1 ? mvWaterfallBooksOf(c1) : 0;
    mathint b2 = n > 2 ? mvWaterfallBooksOf(c2) : 0;
    return b0 + b1 + b2;
}
