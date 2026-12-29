// Inside the deployment's bounds an OTC fill never reverts. Own file: by topic only; it could join otc_slice.

import "../../shared/math.spec";
import "../../shared/tokens/erc20.spec";
import "../../oracle/OracleGate/setup/OracleGate_cvl.spec";
import "../setup/otc/MetaVifi_otc_slice_definitions.spec";

// The call sends no ether: the slice harness's fill wrappers are not payable.
function otcFillSendsNoEther(env e) returns bool {
    return e.msg.value == 0;
}

// The id is a registered currency: CoreLib.currency, each fill's first read, refuses any other.
function otcFillCurrencyRegistered(bytes32 ccy) returns bool {
    return _OtcSlice.fiatTokenOf(ccy) != 0;
}

// The floor's own read answers, as every fill makes it first.
function otcFillFloorReads(bytes32 ccy) returns bool {
    _OtcSlice.forwardHeldOf@withrevert(ccy);
    return !lastReverted;
}

// The widths the books, the FT supply, the rent index and the amount keep, under which a fill's arithmetic fits.
function otcFillWithinWidths(bytes32 ccy, uint256 amount) returns bool {
    address ft = _OtcSlice.fiatTokenOf(ccy);
    return ghostERC20TotalSupply256[ft] < 2^196
        && _OtcSlice.hUOf(ccy) <= max_uint128 && _OtcSlice.zFOf(ccy) <= max_uint128
        && _OtcSlice.qUOf(ccy) <= max_uint128 && _OtcSlice.bUOf(ccy) <= max_uint128
        && _OtcSlice.rentPerShareOf(ccy) < 2^255 && amount <= max_uint128;
}

// The deployment's parameters: an RT supply, a desk fee of at most 5% and a vault share of at most the whole.
function otcFillWithinDeploymentParameters(bytes32 ccy) returns bool {
    address rt = _OtcSlice.redemptionTokenOf(ccy);
    return ghostERC20TotalSupply256[rt] > 0
        && _OtcSlice.gammaOf(ccy) <= 50000000000000000 && _OtcSlice.alphaBpsOf(ccy) <= 10000;
}

// The bounds a registered currency keeps on its books, its amounts and its fee, and the floor's own read; the four
// fills' arithmetic stays in range under them.
function otcSliceWithinBounds(env e, bytes32 ccy, uint256 amount) returns bool {
    bool floorReads = otcFillFloorReads(ccy);
    bool noEther = otcFillSendsNoEther(e);
    bool registered = otcFillCurrencyRegistered(ccy);
    bool widths = otcFillWithinWidths(ccy, amount);
    bool parameters = otcFillWithinDeploymentParameters(ccy);
    return noEther && registered && floorReads && widths && parameters;
}

// Whether the fill the method names reverts, at one currency and one amount.
function otcSliceFillReverts(method f, env e, bytes32 ccy, uint256 amount) returns bool {
    if (f.selector == sig:tryForward(bytes32, uint256).selector) {
        _OtcSlice.tryForward@withrevert(e, ccy, amount);
    } else if (f.selector == sig:tryForwardExactOut(bytes32, uint256).selector) {
        _OtcSlice.tryForwardExactOut@withrevert(e, ccy, amount);
    } else if (f.selector == sig:tryReverse(bytes32, uint256).selector) {
        _OtcSlice.tryReverse@withrevert(e, ccy, amount);
    } else {
        _OtcSlice.tryReverseExactOut@withrevert(e, ccy, amount);
    }
    return lastReverted;
}

// MV-RV-147: within wide bounds, an OTC fill reverts only if a price read or root does.
// UNSAFE: the floor read and the exit root are taken to answer; we lose a fill their own reverts stop
rule rvMvAnOtcFillNeverRevertsInsideTheDeploymentBounds(env e, method f, bytes32 ccy, uint256 amount)
filtered { f -> OTC_SLICE_FILL(f) } {
    bool bounded = otcSliceWithinBounds(e, ccy, amount);

    bool reverted = otcSliceFillReverts(f, e, ccy, amount);

    assert(bounded => !reverted, "a fill under the bounds returns, filled or declined");
}

// MV-RV-147a: an OTC fill at an id no registration wrote reverts.
rule rvMvAnOtcFillRefusesAnUnregisteredCurrency(env e, method f, bytes32 ccy, uint256 amount)
filtered { f -> OTC_SLICE_FILL(f) } {
    require(!otcFillCurrencyRegistered(ccy), "SCOPE: an id with no fiat token, which no registration wrote");

    bool reverted = otcSliceFillReverts(f, e, ccy, amount);

    assert(reverted, "a fill at an unregistered id reverts");
}
