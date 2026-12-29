// A fill within 5 bps of the nav it read can pass 5 bps of the nav after. Own file: the desk scene without its mint setup.

import "../../shared/math.spec";
import "../../shared/tokens/erc20.spec";
import "../../oracle/OracleGate/setup/OracleGate_cvl.spec";
import "../setup/otc/MetaVifi_otc_slice_definitions_band.spec";

// The reach on the band's own measure: the code holds a fill to 5 bps of the nav it read before the fill, and the
// fill moves that nav, so the effect after it can sit past 5 bps of the nav after it.

// --- reachability ---

// MV-RC-214: a forward fill inside 5 bps of the nav it read can be outside afterwards.
// UNSAFE: the exit root is a free function here; we lose that the witness sits on a real root
rule rcMvAFillWithinTheBandItReadCanSitPastTheBandAfterIt(env e, bytes32 ccy, uint256 usdIn) {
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
    mathint capAfter = otcCapOneCurrencyCVL(equityAfter);
    satisfy(filled > 0 && effectAfter <= cap && effectAfter > capAfter,
        "a fill can sit inside the band it read and past the band after it");
}
