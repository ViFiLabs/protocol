// The starting state of the raise's closing-order rules: two live currencies, one registered before the other.

import "./MetaVifi_raise_slice_close_writes_definitions.spec";

// Two registered currencies, the first listed before the second, both live as the call begins.
function setupMvRaiseSliceTwoLiveInOrder(uint256 first, uint256 second) {
    require(first < second && second < 3, "SCOPE: any two of the registry's three slots, in order");
    bytes32 a = _MetaVifiRaise.currencyAt(first);
    bytes32 b = _MetaVifiRaise.currencyAt(second);
    bytes32 c0 = _MetaVifiRaise.currencyAt(0);
    bytes32 c1 = _MetaVifiRaise.currencyAt(1);
    bytes32 c2 = _MetaVifiRaise.currencyAt(2);
    require(a != to_bytes32(0) && b != to_bytes32(0), "SCOPE: both slots hold a currency");
    require(c0 != c1 && (c2 == to_bytes32(0) || (c0 != c2 && c1 != c2)),
        "TRUSTED: the factory registers an id once (CurrencyExists)");
    require(!_MetaVifiRaise.isTerminated(a) && !_MetaVifiRaise.isTerminated(b), "SCOPE: both currencies live");
    setupMvRaiseSlice(a);
    ghostRaiseSliceClosedOf[a] = false;
    ghostRaiseSliceClosedOf[b] = false;
}
