// The order of a raise's write-off: the rent first, a closed currency's claims only after it. Own file: by topic.

import "../../shared/math.spec";
import "../../shared/tokens/erc20.spec";
import "../setup/waterfall/MetaVifi_waterfall_slice_venues.spec";
import "../setup/depth/MetaVifi_raise_slice_definitions.spec";

methods {
    // The core's own registry getter, which refuses a slot past the end, unlike the harness's currencyAt
    function _MetaVifiRaise.currencyIds(uint256) external returns (bytes32) envfree;
    function _MetaVifiRaise.currency(bytes32) external returns (DataTypes.Currency) envfree;
}

// Whether one registry slot holds no currency, or a closed one with no rent left on its book.
function raiseSliceClosedWithNoRent(bool listed, bytes32 id) returns bool {
    return !listed || (_MetaVifiRaise.isTerminated(id) && _MetaVifiRaise.currency(id).bU == 0);
}

// --- high_level ---

// MV-HL-362: a raise cuts holders' claims only with every currency closed and no rent left.
// UNSAFE: a close writes nothing here, so a cut after it is not seen
rule hlMvARaiseCutsClaimsOnlyPastAllTheRent(env e, bytes32 id) {
    bytes32 c0 = _MetaVifiRaise.currencyIds@withrevert(0);
    bool has0 = !lastReverted;
    bytes32 c1 = _MetaVifiRaise.currencyIds@withrevert(1);
    bool has1 = !lastReverted;
    bytes32 c2 = _MetaVifiRaise.currencyIds@withrevert(2);
    bool has2 = !lastReverted;
    setupMvRaiseSlice(id);
    mathint claimsLostBefore = _MetaVifiRaise.currency(id).sLossU;

    _MetaVifiRaise.raise(e);

    assert(_MetaVifiRaise.currency(id).sLossU > claimsLostBefore
        => raiseSliceClosedWithNoRent(has0, c0) && raiseSliceClosedWithNoRent(has1, c1)
            && raiseSliceClosedWithNoRent(has2, c2),
        "the claims are cut only once every currency is closed and the rent is gone");
}
