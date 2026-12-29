// The contract alias, methods entries and helper functions of the MetaVifi OTC slice spec, which imports this file.

import "../../../shared/models/PoolManager_cvl.spec";
import "../../../shared/models/PoolManager_removal_tie_none.spec";

using OtcLibHarness as _OtcSlice;

methods {
    function _OtcSlice.tryForward(bytes32, uint256) external returns (uint256, uint256);
    function _OtcSlice.tryForwardExactOut(bytes32, uint256) external returns (uint256, uint256);
    function _OtcSlice.tryReverse(bytes32, uint256) external returns (uint256, uint256);
    function _OtcSlice.tryReverseExactOut(bytes32, uint256) external returns (uint256, uint256);
    function _OtcSlice.zFOf(bytes32) external returns (uint256) envfree;
    function _OtcSlice.xROf(bytes32) external returns (uint256) envfree;
    function _OtcSlice.hUOf(bytes32) external returns (uint256) envfree;
    function _OtcSlice.qUOf(bytes32) external returns (uint256) envfree;
    function _OtcSlice.bUOf(bytes32) external returns (uint256) envfree;
    function _OtcSlice.gammaOf(bytes32) external returns (uint256) envfree;
    function _OtcSlice.alphaBpsOf(bytes32) external returns (uint256) envfree;
    function _OtcSlice.rentPerShareOf(bytes32) external returns (uint256) envfree;
    function _OtcSlice.premiumLimitOf(bytes32) external returns (uint256) envfree;
    function _OtcSlice.fiatTokenOf(bytes32) external returns (address) envfree;
    function _OtcSlice.redemptionTokenOf(bytes32) external returns (address) envfree;
    function _OtcSlice.rateSourceOf(bytes32) external returns (address) envfree;
    function _OtcSlice.ssammHookOf(bytes32) external returns (address) envfree;
    function _OtcSlice.forwardHeldOf(bytes32) external returns (uint256) envfree;
    function _OtcSlice.sUOf(bytes32) external returns (uint256) envfree;
    function _OtcSlice.terminatedOf(bytes32) external returns (bool) envfree;
    function _OtcSlice.floatOf() external returns (uint256) envfree;
    function _OtcSlice.registryLength() external returns (uint256) envfree;
    function _OtcSlice.registryAt(uint256) external returns (bytes32) envfree;
    function _OtcSlice.poolManagerOf() external returns (address) envfree;
    function _OtcSlice.netFiatOf(bytes32) external returns (int256) envfree;
    function _OtcSlice.netUsdcOf(bytes32) external returns (int256) envfree;
    function _OtcSlice.sBlockOf(bytes32) external returns (uint256) envfree;
    function _OtcSlice.forwardPriceOf(bytes32) external returns (uint256) envfree;
    function _OtcSlice.reversePriceOf(bytes32) external returns (uint256) envfree;

    // SAFE: the ssAMM hook's share total is a free value per hook, fixed within a rule, so it covers any the hook holds
    function _.totalShares() external => ghostOtcSliceShares256[calledContract] expect uint256 UNRESOLVED;

    // SAFE: whether a newer print waits at the gate, a free answer per gate and currency (OracleGate.isPending)
    function _.isPending(bytes32 currencyId) external
        => ghostOtcSlicePrintPending[calledContract][currencyId] expect bool UNRESOLVED;

    // UNSAFE: the exit root as one fixed free function of its inputs; its overflow reverts near 2^256 are answered
    function ExitMath.tryOptimalR(uint256 exitF, uint256 xR, uint256 yF, uint256 pR) internal returns (bool, uint256)
        => tryOptimalROtcSliceCVL(exitF, xR, yF, pR);
}

persistent ghost mapping(address => uint256) ghostOtcSliceShares256;
persistent ghost mapping(address => mapping(bytes32 => bool)) ghostOtcSlicePrintPending;
persistent ghost ghostOtcSliceRootSolved(uint256, uint256, uint256, uint256) returns bool;
persistent ghost ghostOtcSliceRoot(uint256, uint256, uint256, uint256) returns uint256;

// The exit root's answer for one input: whether it is solved and the root, the same pair for the same input.
function tryOptimalROtcSliceCVL(uint256 exitF, uint256 xR, uint256 yF, uint256 pR) returns (bool, uint256) {
    return (ghostOtcSliceRootSolved(exitF, xR, yF, pR), ghostOtcSliceRoot(exitF, xR, yF, pR));
}

// OtcLib's MIN_OTC_GAMMA: the lowest desk fee, WAD, at which a currency's desk may post a price.
definition OTC_MIN_GAMMA() returns mathint = 2 * 10^15;

// The slice's scene: the core's registry lists the one currency the fill runs in, the core holds a float, and the
// currency's links are set: its two tokens nonzero and apart, its gate, and the scene's pool manager. A posted price
// means a fee at or above the desk's minimum.
function otcSliceScene(bytes32 ccy) {
    require(_OtcSlice.registryLength() == 1, "SCOPE: the core's registry lists one currency");
    require(_OtcSlice.registryAt(0) == ccy, "SCOPE: the listed currency is the one the fill runs in");
    require(_OtcSlice.floatOf() > 0, "SCOPE: a core that holds a float");
    address ft = _OtcSlice.fiatTokenOf(ccy);
    address rt = _OtcSlice.redemptionTokenOf(ccy);
    require(ft != 0 && rt != 0 && ft != rt, "SCOPE: the currency's two tokens, nonzero and apart");
    require(_OtcSlice.rateSourceOf(ccy) != 0, "SCOPE: the currency's gate");
    require(_OtcSlice.otcOf[ccy].pFwd == 0 && _OtcSlice.otcOf[ccy].pRev == 0
        || _OtcSlice.gammaOf(ccy) >= OTC_MIN_GAMMA(),
        "SAFE: OtcLib.setPrices, the prices' one writer, refuses a fee under the minimum; gamma is written once");
    setupPoolManager(_OtcSlice.poolManagerOf());
}

// Whether a method is one of the slice's four fills.
definition OTC_SLICE_FILL(method f) returns bool =
    f.selector == sig:tryForward(bytes32, uint256).selector
    || f.selector == sig:tryForwardExactOut(bytes32, uint256).selector
    || f.selector == sig:tryReverse(bytes32, uint256).selector
    || f.selector == sig:tryReverseExactOut(bytes32, uint256).selector;

// The fill the method names, at one currency and one amount: the filled amount and the amount delivered or paid.
function otcSliceFill(method f, env e, bytes32 ccy, uint256 amount) returns (uint256, uint256) {
    uint256 filled;
    uint256 out;
    if (f.selector == sig:tryForward(bytes32, uint256).selector) {
        filled, out = _OtcSlice.tryForward(e, ccy, amount);
    } else if (f.selector == sig:tryForwardExactOut(bytes32, uint256).selector) {
        filled, out = _OtcSlice.tryForwardExactOut(e, ccy, amount);
    } else if (f.selector == sig:tryReverse(bytes32, uint256).selector) {
        filled, out = _OtcSlice.tryReverse(e, ccy, amount);
    } else {
        filled, out = _OtcSlice.tryReverseExactOut(e, ccy, amount);
    }
    return (filled, out);
}
