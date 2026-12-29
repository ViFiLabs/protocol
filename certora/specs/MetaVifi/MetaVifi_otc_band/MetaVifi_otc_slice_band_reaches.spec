// A forward desk fill can be clipped by the band on nav(). Own file: the band's own harness and scene.

import "../../shared/math.spec";
import "../../shared/tokens/erc20.spec";
import "../../oracle/OracleGate/setup/OracleGate_cvl.spec";
import "../setup/otc/MetaVifi_otc_slice_definitions_band.spec";

// The reaches of the desk's bound on nav() over the slice's scene with one listed currency, read the way OtcLib
// reads it, the exit root one fixed free function of its inputs.

// --- reachability ---

// MV-RC-212: a forward desk fill can be clipped by the band and stop at its top.
// UNSAFE: the exit root is a free function here; we lose that the witness sits on a real root
rule rcMvAForwardFillCanBeClippedByTheBand(env e, bytes32 ccy, uint256 usdIn) {
    otcBandScene(ccy);
    bool okBefore;
    mathint effectBefore;
    mathint equity;
    okBefore, effectBefore, equity = otcReadCVL(ccy);
    mathint cap = otcCapOneCurrencyCVL(equity);

    uint256 filled;
    uint256 ftOut;
    filled, ftOut = _OtcSlice.tryForward(e, ccy, usdIn);

    bool okAfter;
    mathint effectAfter;
    mathint equityAfter;
    okAfter, effectAfter, equityAfter = otcReadCVL(ccy);
    mathint left = _OtcSlice.zFOf(ccy) - _OtcSlice.forwardHeldOf(ccy);
    mathint p = _OtcSlice.forwardPriceOf(ccy);
    satisfy(0 < filled && filled < usdIn && effectBefore < cap && effectAfter <= cap && effectAfter + 2 > cap
        && left * 10^18 > (2 + 2 * 10^12) * p + 10^18,
        "the band can stop a forward fill at its top with parked fiat left");
}
