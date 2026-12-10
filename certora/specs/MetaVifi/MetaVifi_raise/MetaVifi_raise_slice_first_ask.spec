// The raise first asks the first currency its capacity share. Own file: by topic only; it could join raise_slice_close_covered.

import "../../shared/math.spec";
import "../../shared/tokens/erc20.spec";
import "../setup/waterfall/MetaVifi_waterfall_slice_venues.spec";
import "../setup/depth/MetaVifi_raise_slice_definitions.spec";

// MV-UT-64: the raise first asks the first registered currency for its capacity share of the loss, capped.
rule utMvTheRaiseFirstAsksTheFirstCurrencyItsShare(env e) {
    bytes32 first = _MetaVifiRaise.currencyAt(0);
    setupMvRaiseSlice(first);
    uint256 residual;
    uint256 vaultClaim;
    residual, vaultClaim = _MetaVifiRaise.impairmentResidual(e);
    mathint capacity = _MetaVifiRaise.liquidCapacity(first);
    mathint total = _MetaVifiRaise.liquidCapacityTotal();
    ghostRaiseSlicePulls = 0;

    _MetaVifiRaise.raise(e);

    mathint share = total > 0 ? (residual - vaultClaim) * capacity / total : 0;
    mathint ask = share < capacity ? share : capacity;
    assert(ask > 0 => ghostRaiseSliceFirstPullId == first && ghostRaiseSliceFirstPullAsk == ask * 1000000000000,
        "the first pull asks the first currency its pro rata share");
}
