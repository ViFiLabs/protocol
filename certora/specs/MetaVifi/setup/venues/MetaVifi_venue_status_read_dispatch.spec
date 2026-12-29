// The venue status scene with every read of a venue, AycLib's and the harness's own, answered by the venue stand-ins.

import "MetaVifi_venue_status_definitions.spec";

methods {
    // SAFE: AycLib.status reads each venue off its stand-in; every rule here lists the two stand-ins alone
    unresolved external in AycLib._ => DISPATCH [
        _.valuationInUSDC(),
        _.priceUpdatedAt(),
        _.principal()
    ] default NONDET;

    // SAFE: a rule's own read of a venue runs in the harness and lands on the same stand-in as the library's
    unresolved external in AycStatusHarness._ => DISPATCH [
        _.valuationInUSDC(),
        _.priceUpdatedAt(),
        _.principal()
    ] default NONDET;
}
