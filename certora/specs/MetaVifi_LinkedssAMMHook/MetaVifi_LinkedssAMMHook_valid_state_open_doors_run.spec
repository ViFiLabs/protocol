// Entry file for MS-VS-02 at the one door its Timeout left open. Own file: the per-door twin.

import "MetaVifi_LinkedssAMMHook_valid_state.spec";

// UNSAFE: conf cuts expansion, contraction from every property

// SCOPE: valid_state_open_claim_rent.conf names ONE door by its "method" key, claimRent(bytes32,address), so a pass
// shows MS-VS-02 (thetaClockReadsTheLiveTheta) preserved by that door alone. MetaVifi_LinkedssAMMHook/valid_state.conf
// timed out on it at 75 min with 9 asserts Verified and only claimRent open. The other
// doors are covered by that shipped run, not here: the row may be filled only from its Verified legs plus this twin,
// never from this twin alone. The preserved block's requireInvariant (belowFloorImpliesOpenBreachWithTheRealHook)
// stands as shipped; this twin proves nothing about it.
use invariant thetaClockReadsTheLiveTheta;
