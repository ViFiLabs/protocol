// The AYC cap slice with every read of a venue, AycLib's and the harness's own, answered by the venue stand-ins.

import "MetaVifi_ayc_cap_slice_definitions.spec";

methods {
    // SAFE: the cap step reads each venue off its stand-in; every rule here claims only on the two stand-ins' list
    unresolved external in AycLib._ => DISPATCH [
        _.valuationInUSDC(),
        _.priceUpdatedAt(),
        _.principal()
    ] default NONDET;

    // SAFE: a rule's own read of a venue runs in the harness and lands on the cap step's stand-in
    unresolved external in AycLibCapHarness._ => DISPATCH [
        _.valuationInUSDC(),
        _.priceUpdatedAt(),
        _.principal()
    ] default NONDET;
}
