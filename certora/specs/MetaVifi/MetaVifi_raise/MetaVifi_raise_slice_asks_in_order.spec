// A raise first asks each currency its share of the need. Own file: its own model of the raise's pulls.

import "../../shared/math.spec";
import "../../shared/tokens/erc20.spec";
import "../setup/waterfall/MetaVifi_waterfall_slice_venues.spec";
import "../setup/depth/MetaVifi_raise_slice_pulls_definitions.spec";
import "../setup/venues/MetaVifi_ayc_fund_dispatch.spec";
import "../setup/depth/MetaVifi_raise_slice_upgrade_surface.spec";

methods {
    // The core's own registry getter, which refuses a slot past the end, unlike the harness's currencyAt
    function _MetaVifiRaise.currencyIds(uint256) external returns (bytes32) envfree;
}

// The dollars the first pass asks of a listed slot: its share of the need, capped by its capacity and the need open.
function mvRaiseSliceShareAskCVL(bool listed, mathint need, mathint capacity, mathint total, mathint stillOpen)
    returns mathint
{
    mathint share = listed && total > 0 ? need * capacity / total : 0;
    mathint capped = share < capacity ? share : capacity;
    return capped < stillOpen ? capped : stillOpen;
}

// Whether pull number pullNo ran on the currency with that ask in redemption tokens; true where no ask is due.
function mvRaiseSlicePullAskedCVL(mathint pullNo, bytes32 id, mathint ask) returns bool {
    return ask <= 0 || (ghostRaiseSlicePulls > pullNo && ghostRaiseSlicePullId[pullNo] == id
        && ghostRaiseSlicePullAsk[pullNo] == ask * 10^12);
}

// MV-HL-218: a raise first asks each currency its loss share, capped by capacity and the remainder.
// NOTE: The sweep after the first pass is left out: its capacity stays unlowered.
rule hlMvTheRaiseFirstAsksEachDistinctCurrencyItsCappedShare(env e) {
    bytes32 c0 = _MetaVifiRaise.currencyIds@withrevert(0);
    bool has0 = !lastReverted;
    bytes32 c1 = _MetaVifiRaise.currencyIds@withrevert(1);
    bool has1 = !lastReverted;
    bytes32 c2 = _MetaVifiRaise.currencyIds@withrevert(2);
    bool has2 = !lastReverted;
    bool distinctIds = (!has1 || c0 != c1) && (!has2 || (c0 != c2 && c1 != c2));
    uint256 residual;
    uint256 vaultClaim;
    residual, vaultClaim = _MetaVifiRaise.impairmentResidual(e);
    mathint cap0 = _MetaVifiRaise.liquidCapacity(c0);
    mathint cap1 = _MetaVifiRaise.liquidCapacity(c1);
    mathint cap2 = _MetaVifiRaise.liquidCapacity(c2);
    mathint total = _MetaVifiRaise.liquidCapacityTotal();
    ghostRaiseSlicePulls = 0;

    _MetaVifiRaise.raise(e);

    mathint need = residual - vaultClaim;
    mathint ask0 = mvRaiseSliceShareAskCVL(has0, need, cap0, total, need);
    mathint pull1 = ask0 > 0 ? 1 : 0;
    mathint open1 = ask0 > 0 ? need - ghostRaiseSlicePullRaised[0] : need;
    mathint ask1 = mvRaiseSliceShareAskCVL(has1, need, cap1, total, open1);
    mathint pull2 = ask1 > 0 ? pull1 + 1 : pull1;
    mathint open2 = ask1 > 0 ? open1 - ghostRaiseSlicePullRaised[pull1] : open1;
    mathint ask2 = mvRaiseSliceShareAskCVL(has2, need, cap2, total, open2);
    bool asked0 = mvRaiseSlicePullAskedCVL(0, c0, ask0);
    bool asked1 = mvRaiseSlicePullAskedCVL(pull1, c1, ask1);
    bool asked2 = mvRaiseSlicePullAskedCVL(pull2, c2, ask2);

    assert(distinctIds => asked0 && asked1 && asked2,
        "each listed currency's first pull asks its capped share in order");
}
