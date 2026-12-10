// A venue silent past its window counts below its watermark. Own file: its own ghost and hook lines.

import "../../shared/env.spec";
import "../../shared/math.spec";
import "../../ayc/BaseAYCAdapter/setup/BaseAYCAdapter_cvl.spec";
import "../setup/venues/MetaVifi_venue_status_definitions.spec";

// The watermark each venue's load reads, bound at the load, so the premises below can name it before the call.
ghost mapping(address => uint256) ghostMvSilentWindowMarked256;

hook Sload uint256 value aycMarked[KEY address venue] {
    require(ghostMvSilentWindowMarked256[venue] == value, "SAFE: binds the read to the venue's watermark");
}

// The registry lists the two stand-ins, venue A carries a watermark, and its positive window, stamped, has ended.
function requireVenueAsFreezeWindowOver(env e) {
    require(mvVenueStatusListsTheTwoStandIns(), "SCOPE: the registry lists the two stand-ins");
    mathint window = _AycStatus.freezeWindowOf(_AycVenueA);
    mathint since = _AycStatus.silentSinceOf(_AycVenueA);
    require(window > 0 && since > 0 && e.block.timestamp >= since + window,
        "SCOPE: venue A's positive freeze window, stamped by a mark, has ended");
    require(ghostMvSilentWindowMarked256[_AycVenueA] > 0, "SCOPE: venue A carries a positive watermark");
}

// --- unit_tests ---

// MV-UT-158: a venue silent past its freeze window counts below its watermark.
rule utMvAVenueSilentPastItsFreezeWindowCountsBelowItsWatermark(env e) {
    setupMvVenueStatus(e);
    requireVenueAsFreezeWindowOver(e);

    uint256 value;
    bool trusted;
    value, trusted = _AycStatus.readOf(e, _AycVenueA);

    assert(!trusted => to_mathint(value) < to_mathint(ghostMvSilentWindowMarked256[_AycVenueA]),
        "after the window, a silent venue's count falls under its watermark");
}

// --- reachability ---

// MV-RC-84: a venue silent past its freeze window can count at its whole watermark.
rule rcMvAVenueSilentPastItsFreezeWindowCanCountAtItsWholeWatermark(env e) {
    setupMvVenueStatus(e);
    requireVenueAsFreezeWindowOver(e);

    uint256 value;
    bool trusted;
    value, trusted = _AycStatus.readOf(e, _AycVenueA);

    satisfy(!trusted && to_mathint(value) == to_mathint(ghostMvSilentWindowMarked256[_AycVenueA]),
        "the window can end with the venue still counted at its watermark");
}
