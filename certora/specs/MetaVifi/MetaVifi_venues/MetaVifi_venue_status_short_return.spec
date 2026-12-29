// A short value read and the status call. Own file: its own ghost, hook and using lines.

import "../../shared/env.spec";
import "../../shared/math.spec";
import "../../ayc/BaseAYCAdapter/setup/BaseAYCAdapter_cvl.spec";
import "../setup/venues/MetaVifi_ayc_fund_dispatch.spec";
import "../setup/venues/MetaVifi_venue_status_definitions.spec";

using AycVenueShortReturn as _AycVenueShort;

// The watermark each venue's load reads, bound at the load, so the bounds below can name it before the call.
ghost mapping(address => uint256) ghostMvShortReturnMarked256;

hook Sload uint256 value aycMarked[KEY address venue] {
    require(ghostMvShortReturnMarked256[venue] == value, "SCOPE: binds the ghost to the watermark the code loads");
}

// The registry lists two venues: the stand-in A first, then the venue whose value read returns 16 bytes.
function mvShortReturnListed() returns bool {
    return _AycStatus.venueCount() == 2 && _AycStatus.venueAt(0) == _AycVenueA
        && _AycStatus.venueAt(1) == _AycVenueShort;
}

// Every amount the status call adds stays under 2^128, so none of its sums can overflow.
function mvShortReturnSmall() returns bool {
    return _AycVenueA.valuationAt(_AycVenueA.stateCount()) < 2^128
        && ghostMvShortReturnMarked256[_AycVenueA] < 2^128 && ghostMvShortReturnMarked256[_AycVenueShort] < 2^128
        && _AycStatus.silentSinceOf(_AycVenueA) < 2^128 && _AycStatus.freezeWindowOf(_AycVenueA) < 2^128
        && _AycStatus.silentSinceOf(_AycVenueShort) < 2^128 && _AycStatus.freezeWindowOf(_AycVenueShort) < 2^128;
}

// MV-RV-151: a venue whose value read returns under 32 bytes never makes status revert.
// NOTE: One listed stand-in and one short-return venue, every amount under 2^128.
// UNSAFE: only amounts under 2^128 are checked
rule rvMvAShortValueReturnNeverRevertsStatus(env e) {
    setupMvVenueStatus(e);
    bool listed = mvShortReturnListed();
    bool small = mvShortReturnSmall();

    _AycStatus.status@withrevert(e);
    bool reverted = lastReverted;

    assert(listed && small && e.msg.value == 0 => !reverted,
        "a short answer from a venue never reverts the status call");
}

// MV-RC-82a: the status call can complete and count a venue with a short answer as silent.
rule rcMvAStatusCallCompletesOnAShortValueReturn(env e) {
    setupMvVenueStatus(e);
    bool listed = mvShortReturnListed();
    bool small = mvShortReturnSmall();
    bool holds = ghostMvShortReturnMarked256[_AycVenueShort] > 0;

    uint256 total;
    address[] unreadable;
    uint256 frozenHeld;
    total, unreadable, frozenHeld = _AycStatus.status(e);

    satisfy(listed && small && holds && unreadable.length == 1 && unreadable[0] == _AycVenueShort,
        "the status call completes and names the venue with the short answer unreadable");
}
