// What a raise writes off past the currencies' equity: rent first, then closed currencies' claims. Own file: by topic.

import "../../shared/math.spec";
import "../../shared/tokens/erc20.spec";
import "../setup/waterfall/MetaVifi_waterfall_slice_venues.spec";
import "../setup/depth/MetaVifi_raise_slice_definitions.spec";

methods {
    // The core's own registry getter, which refuses a slot past the end, unlike the harness's currencyAt
    function _MetaVifiRaise.currencyIds(uint256) external returns (bytes32) envfree;
    function _MetaVifiRaise.currency(bytes32) external returns (DataTypes.Currency) envfree;
    function _MetaVifiRaise.aycMarked(address) external returns (uint256) envfree;
}

// The rent and the holders' claims a loss wrote off one listed currency, not yet claimed; zero for an empty slot.
function raiseSliceWrittenOffOf(bool listed, bytes32 id) returns mathint {
    if (!listed) {
        return 0;
    }
    return _MetaVifiRaise.currency(id).bLossU + _MetaVifiRaise.currency(id).sLossU;
}

// --- high_level ---

// MV-HL-198a: with no close or write-off, a raise reports all it did not realize as unmet.
rule hlMvARaiseWithoutAWriteOffReportsTheRestAsUnmet(env e) {
    bytes32 c0 = _MetaVifiRaise.currencyIds@withrevert(0);
    bool has0 = !lastReverted;
    bytes32 c1 = _MetaVifiRaise.currencyIds@withrevert(1);
    bool has1 = !lastReverted;
    bytes32 c2 = _MetaVifiRaise.currencyIds@withrevert(2);
    bool has2 = !lastReverted;
    setupMvRaiseSlice(c0);
    mathint off0 = raiseSliceWrittenOffOf(has0, c0);
    mathint off1 = raiseSliceWrittenOffOf(has1, c1);
    mathint off2 = raiseSliceWrittenOffOf(has2, c2);
    uint256 residual;
    uint256 vaultClaim;
    residual, vaultClaim = _MetaVifiRaise.impairmentResidual(e);
    ghostRaiseSliceClosed = false;

    uint256 realized;
    uint256 unmet;
    realized, unmet = _MetaVifiRaise.raise(e);

    bool wroteNothingOff = raiseSliceWrittenOffOf(has0, c0) == off0 && raiseSliceWrittenOffOf(has1, c1) == off1
        && raiseSliceWrittenOffOf(has2, c2) == off2;
    assert(!ghostRaiseSliceClosed && wroteNothingOff => realized + unmet == residual - vaultClaim,
        "with no close and no write-off, realized and unmet add up to the loss past the claim");
}

// MV-HL-216a: a raise's own cuts to three watermarks total at most its realized and written-off amounts.
// UNSAFE: the final mark inside a close the raise forces is not run; its cut to the watermarks is not bounded
rule hlMvARaiseLowersTheWatermarksByNoMoreThanItRealizedAndWroteOff(env e, address v0, address v1, address v2) {
    bytes32 c0 = _MetaVifiRaise.currencyIds@withrevert(0);
    bool has0 = !lastReverted;
    bytes32 c1 = _MetaVifiRaise.currencyIds@withrevert(1);
    bool has1 = !lastReverted;
    bytes32 c2 = _MetaVifiRaise.currencyIds@withrevert(2);
    bool has2 = !lastReverted;
    // A venue named twice would count its fall twice, a listed id repeated its write-off.
    bool distinct = v0 != v1 && v0 != v2 && v1 != v2 && (!has1 || c1 != c0) && (!has2 || (c2 != c0 && c2 != c1));
    mathint offBefore = raiseSliceWrittenOffOf(has0, c0) + raiseSliceWrittenOffOf(has1, c1)
        + raiseSliceWrittenOffOf(has2, c2);
    mathint markedBefore = _MetaVifiRaise.aycMarked(v0) + _MetaVifiRaise.aycMarked(v1) + _MetaVifiRaise.aycMarked(v2);

    uint256 realized;
    uint256 unmet;
    realized, unmet = _MetaVifiRaise.raise(e);

    mathint writtenOff = raiseSliceWrittenOffOf(has0, c0) + raiseSliceWrittenOffOf(has1, c1)
        + raiseSliceWrittenOffOf(has2, c2) - offBefore;
    mathint fall = markedBefore - _MetaVifiRaise.aycMarked(v0) - _MetaVifiRaise.aycMarked(v1)
        - _MetaVifiRaise.aycMarked(v2);
    assert(distinct => fall <= realized + writtenOff,
        "the marks drop in sum by at most what was realized and written off");
}

// MV-HL-247a: a raise moves a terminated currency's escrow and rent only into their loss books.
rule hlMvARaiseMovesATerminatedCurrencysBooksOnlyIntoItsLossBooks(env e, bytes32 id) {
    setupMvRaiseSlice(id);
    require(_MetaVifiRaise.isTerminated(id), "SCOPE: a currency terminated before the call");
    mathint escrowBefore = _MetaVifiRaise.currency(id).sU + _MetaVifiRaise.currency(id).sLossU;
    mathint rentBefore = _MetaVifiRaise.currency(id).bU + _MetaVifiRaise.currency(id).bLossU;
    mathint hubBefore = _MetaVifiRaise.currency(id).hU;
    mathint feeBefore = _MetaVifiRaise.currency(id).qU;

    _MetaVifiRaise.raise(e);

    assert(_MetaVifiRaise.currency(id).sU + _MetaVifiRaise.currency(id).sLossU == escrowBefore
        && _MetaVifiRaise.currency(id).bU + _MetaVifiRaise.currency(id).bLossU == rentBefore,
        "what leaves the escrow or the rent book enters its loss book");
    assert(_MetaVifiRaise.currency(id).hU == hubBefore && _MetaVifiRaise.currency(id).qU == feeBefore,
        "the hub and the fee book stay as they were");
}

// --- reachability ---

// MV-RC-277: a raise can write off both the rent and the escrow of a terminated currency.
rule rcMvARaiseCanWriteOffATerminatedCurrencysRentAndEscrow(env e, bytes32 id) {
    setupMvRaiseSlice(id);
    require(_MetaVifiRaise.isTerminated(id), "SCOPE: a currency terminated before the call");
    mathint escrowLossBefore = _MetaVifiRaise.currency(id).sLossU;
    mathint rentLossBefore = _MetaVifiRaise.currency(id).bLossU;

    _MetaVifiRaise.raise(e);

    satisfy(_MetaVifiRaise.currency(id).sLossU > escrowLossBefore
        && _MetaVifiRaise.currency(id).bLossU > rentLossBefore,
        "a raise writes off a terminated currency's rent and escrow");
}
