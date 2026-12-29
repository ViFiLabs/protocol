// A raise closing nothing writes the live hubs down by what it realized, when they hold it. Own file: by topic only.

import "../../shared/math.spec";
import "../../shared/tokens/erc20.spec";
import "../setup/waterfall/MetaVifi_waterfall_slice_venues.spec";
import "../setup/depth/MetaVifi_raise_slice_definitions.spec";

methods {
    // The core's own registry getter, which refuses a slot past the end, unlike the harness's currencyAt
    function _MetaVifiRaise.currencyIds(uint256) external returns (bytes32) envfree;
    function _MetaVifiRaise.currency(bytes32) external returns (DataTypes.Currency) envfree;
}

// A listed slot's hub, zero past the end of the registry. The core's currency view refuses an id never registered,
// which no listed slot holds on the code.
function raiseSliceHubOf(bool listed, bytes32 id) returns mathint {
    if (!listed) {
        return 0;
    }
    return _MetaVifiRaise.currency(id).hU;
}

// MV-HL-219: a raise that closes nothing takes exactly its realized amount from live hubs holding it.
// UNSAFE: pulls here add nothing to the hubs, so only the write-down is checked
rule hlMvARaiseWritesTheHubsDownByExactlyWhatItRealized(env e) {
    bytes32 c0 = _MetaVifiRaise.currencyIds@withrevert(0);
    bool has0 = !lastReverted;
    bytes32 c1 = _MetaVifiRaise.currencyIds@withrevert(1);
    bool has1 = !lastReverted;
    bytes32 c2 = _MetaVifiRaise.currencyIds@withrevert(2);
    bool has2 = !lastReverted;
    setupMvRaiseSlice(c0);
    // A listed id repeated would count its hub twice in the sums below.
    bool distinct = (!has1 || c1 != c0) && (!has2 || (c2 != c0 && c2 != c1));
    mathint hub0 = raiseSliceHubOf(has0, c0);
    mathint hub1 = raiseSliceHubOf(has1, c1);
    mathint hub2 = raiseSliceHubOf(has2, c2);
    mathint live = (_MetaVifiRaise.isTerminated(c0) ? 0 : hub0) + (_MetaVifiRaise.isTerminated(c1) ? 0 : hub1)
        + (_MetaVifiRaise.isTerminated(c2) ? 0 : hub2);
    // A closing here is the slice's recorder, which writes none of what a real closing writes.
    ghostRaiseSliceClosed = false;

    uint256 realized;
    uint256 unmet;
    realized, unmet = _MetaVifiRaise.raise(e);

    mathint fall = (hub0 - raiseSliceHubOf(has0, c0)) + (hub1 - raiseSliceHubOf(has1, c1))
        + (hub2 - raiseSliceHubOf(has2, c2));
    assert(distinct && live >= to_mathint(realized) && !ghostRaiseSliceClosed => fall == to_mathint(realized),
        "the hubs fall by the realized amount, once");
}
