// How one venue is read, silent, empty or fresh. Own file: it runs with the status scene's registry mirrors.

import "../../shared/env.spec";
import "../../shared/math.spec";
import "../../ayc/BaseAYCAdapter/setup/BaseAYCAdapter_cvl.spec";
import "../setup/venues/MetaVifi_venue_status_reads_definitions.spec";

// MV-UT-247: a silent or stale venue reads its watermark, untrusted, or a trusted zero once its principal answers zero.
rule utMvASilentVenueReadsItsWatermarkUnlessItsPrincipalAnswersZero(env e) {
    setupMvVenueStatus(e);
    require(mvVenueStatusListsTheTwoStandIns(), "SCOPE: the registry lists the two stand-ins");
    uint256 s = _AycVenueA.stateCount();
    bool fresh = mvVenueStatusFirstReadsFresh(e, s);
    bool empty = mvVenueStatusFirstPrincipalAnswersZero(s);
    mathint marked = ghostMvVenueStatusMarked256[_AycVenueA];

    uint256 value;
    bool trusted;
    value, trusted = _AycStatus.readOf(e, _AycVenueA);

    assert(!fresh => (empty ? (trusted && value == 0) : (!trusted && to_mathint(value) == marked)),
        "a silent or stale venue reads its watermark, or a trusted zero once its principal answers zero");
}

// MV-UT-248: a fresh venue reads trusted at its live valuation, a zero-cap one held to its watermark.
rule utMvAFreshVenueReadsTrustedAtItsLiveValuation(env e) {
    setupMvVenueStatus(e);
    require(mvVenueStatusListsTheTwoStandIns(), "SCOPE: the registry lists the two stand-ins");
    uint256 s = _AycVenueA.stateCount();
    bool fresh = mvVenueStatusFirstReadsFresh(e, s);
    mathint live = _AycVenueA.valuationAt(s);
    mathint marked = ghostMvVenueStatusMarked256[_AycVenueA];
    mathint held = ghostMvVenueStatusCap256[_AycVenueA] == 0 && live > marked ? marked : live;

    uint256 value;
    bool trusted;
    value, trusted = _AycStatus.readOf(e, _AycVenueA);

    assert(fresh => trusted && to_mathint(value) == held,
        "a fresh venue reads trusted at its live valuation, a zero-cap venue no higher than its watermark");
}
