// A silent venue counts as frozen while its window is open. Own file: it runs without the ghosts and hooks its siblings declare.

import "../../shared/env.spec";
import "../../shared/math.spec";
import "../../ayc/BaseAYCAdapter/setup/BaseAYCAdapter_cvl.spec";
import "../setup/venues/MetaVifi_venue_status_definitions.spec";

// MV-UT-103: a silent venue counts in the frozen sum exactly while its positive window is open or unstamped.
rule utMvASilentVenueCountsInTheFrozenSumExactlyInsideItsWindow(env e) {
    setupMvVenueStatus(e);
    require(mvVenueStatusListsTheTwoStandIns(), "SCOPE: the registry lists the two stand-ins");
    uint256 valueA;
    bool trustedA;
    valueA, trustedA = _AycStatus.readOf(e, _AycVenueA);
    uint256 valueB;
    bool trustedB;
    valueB, trustedB = _AycStatus.readOf(e, _AycVenueB);
    mathint windowA = _AycStatus.freezeWindowOf(_AycVenueA);
    mathint sinceA = _AycStatus.silentSinceOf(_AycVenueA);
    mathint windowB = _AycStatus.freezeWindowOf(_AycVenueB);
    mathint sinceB = _AycStatus.silentSinceOf(_AycVenueB);
    bool countsA = !trustedA && windowA > 0 && (sinceA == 0 || e.block.timestamp < sinceA + windowA);
    bool countsB = !trustedB && windowB > 0 && (sinceB == 0 || e.block.timestamp < sinceB + windowB);

    uint256 total;
    address[] unreadable;
    uint256 frozenHeld;
    total, unreadable, frozenHeld = _AycStatus.status(e);

    assert(frozenHeld == (countsA ? valueA : 0) + (countsB ? valueB : 0),
        "the frozen sum holds each silent venue inside its window, no other");
}
