// The setup of the desk's bound on nav() as OtcLib reads it, over the harness's real reads and the slice's exit root;
// its name sorts after the slice's definitions, whose alias its methods entries read.

import "MetaVifi_otc_slice_definitions.spec";

methods {
    function _OtcSlice.pooledFOf(bytes32) external returns (uint256) envfree;
    function _OtcSlice.curveXROf(bytes32) external returns (uint256) envfree;
    function _OtcSlice.curveYFOf(bytes32) external returns (uint256) envfree;
    function _OtcSlice.pRateOf(bytes32) external returns (uint256) envfree;
    function _OtcSlice.ftSupplyOf(bytes32) external returns (uint256) envfree;
    function _OtcSlice.rtSupplyOf(bytes32) external returns (uint256) envfree;
}

// OtcLib's units: a raw USDC unit in WAD, the bound's bps and their denominator.
definition OTC_USDC_TO_WAD() returns mathint = 10^12;
definition OTC_NAV_CAP_BPS() returns mathint = 5;
definition OTC_BPS() returns mathint = 10000;

// The band's scene: the slice's, the exit root unsolved at a zero rate as tryOptimalR's first line returns, so a
// terminated currency, which _standing reads at zero, fills nothing, as in the code; and solved at every other rate,
// since tryOptimalR returns false at a zero rate only.
function otcBandScene(bytes32 ccy) {
    otcSliceScene(ccy);
    require(forall uint256 exitF. forall uint256 xR. forall uint256 yF. !ghostOtcSliceRootSolved(exitF, xR, yF, 0),
        "SAFE: the root is unsolved at a zero rate, as in the code");
    require(forall uint256 exitF. forall uint256 xR. forall uint256 yF. forall uint256 pR.
        pR != 0 => ghostOtcSliceRootSolved(exitF, xR, yF, pR),
        "SAFE: a nonzero rate is solved, as in the code");
}

// OtcLib._exitAt over the slice's root: solved or not, and the root rounded up to USDC precision.
function otcExitAtCVL(mathint circ, uint256 xR, uint256 yF, uint256 pR) returns (bool, mathint) {
    bool solved;
    uint256 r;
    solved, r = tryOptimalROtcSliceCVL(require_uint256(circ), xR, yF, pR);
    mathint rounded = ((r + OTC_USDC_TO_WAD() - 1) / OTC_USDC_TO_WAD()) * OTC_USDC_TO_WAD();
    return (solved, rounded);
}

// OtcLib._read's verdict on one currency: whether its desk effect can be computed, the effect (truncated toward zero,
// as the library's int division) and the currency's equity at exit value.
function otcReadCVL(bytes32 ccy) returns (bool, mathint, mathint) {
    mathint netUsdc = _OtcSlice.netUsdcOf(ccy);
    mathint netFiat = _OtcSlice.netFiatOf(ccy);
    mathint assets = (_OtcSlice.sUOf(ccy) + _OtcSlice.hUOf(ccy) + _OtcSlice.qUOf(ccy)) * OTC_USDC_TO_WAD();
    if (_OtcSlice.rtSupplyOf(ccy) == 0) {
        return (true, netUsdc, assets);
    }
    mathint supply = _OtcSlice.ftSupplyOf(ccy);
    mathint pooledF = _OtcSlice.pooledFOf(ccy);
    mathint parked = _OtcSlice.zFOf(ccy);
    if (supply < pooledF + parked) {
        return (false, 0, 0);
    }
    mathint circ = supply - pooledF - parked;
    uint256 xR = _OtcSlice.curveXROf(ccy);
    uint256 yF = _OtcSlice.curveYFOf(ccy);
    uint256 pR = _OtcSlice.pRateOf(ccy);
    bool okNow;
    mathint eNow;
    okNow, eNow = otcExitAtCVL(circ, xR, yF, pR);
    mathint base = circ - netFiat;
    bool okBase;
    mathint eBaseRead;
    okBase, eBaseRead = otcExitAtCVL(base < 0 ? 0 : base, xR, yF, pR);
    mathint eBase = netFiat == 0 ? eNow : eBaseRead;
    bool ok = okNow && base >= 0 && (netFiat == 0 || okBase);
    mathint moved = eNow - eBase;
    mathint movedUsdc = moved >= 0 ? moved / OTC_USDC_TO_WAD() : 0 - ((0 - moved) / OTC_USDC_TO_WAD());
    mathint equity = assets > eNow ? assets - eNow : 0;
    return (ok, netUsdc - movedUsdc, equity);
}

// OtcLib._standing's half-width of the band with one listed currency: 5 bps of nav() the way the library sums it,
// the float and the currency's equity, in USDC.
function otcCapOneCurrencyCVL(mathint equity) returns mathint {
    mathint navUsdc = (_OtcSlice.floatOf() * OTC_USDC_TO_WAD() + equity) / OTC_USDC_TO_WAD();
    return navUsdc * OTC_NAV_CAP_BPS() / OTC_BPS();
}
