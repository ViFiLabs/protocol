// At one pass per loop, a round trip across a print in one block pays out at most the USDC it took. Own file: by topic.

import "../../shared/math.spec";
import "../../shared/tokens/erc20.spec";
import "../../oracle/OracleGate/setup/OracleGate_cvl.spec";
import "../setup/otc/MetaVifi_otc_slice_definitions.spec";

// The OTC round trip across one print in one block at one pass per loop: the round-trip rule and the reach of its
// premise on their own scene, each read with every loop of the two fills at one pass.

// --- high_level ---

// MV-HL-251a: one currency listed, full OTC round trips across a print within 25% never gain USDC.
// NOTE: One print moves the model's rate within the widest band, in one block.
// UNSAFE: a second listed currency, a print past 25% and a part sale are not checked
rule hlMvAnOtcRoundTripAcrossAPrintPaysOutNoMoreThanItTookAtOnePass(env e, bytes32 ccy, uint256 usdIn,
    uint256 printRate) {
    address gate = _OtcSlice.rateSourceOf(ccy);
    mathint rateBefore = ghostOgCvlRate256[gate][ccy];

    uint256 filledIn;
    uint256 ftOut;
    filledIn, ftOut = _OtcSlice.tryForward(e, ccy, usdIn);

    ghostOgCvlRate256[gate][ccy] = printRate;

    uint256 filledBack;
    uint256 usdcOut;
    filledBack, usdcOut = _OtcSlice.tryReverse(e, ccy, ftOut);

    mathint move = printRate > rateBefore ? printRate - rateBefore : rateBefore - printRate;
    assert(move * 10000 <= rateBefore * 2500 && filledBack == ftOut => usdcOut <= filledIn,
        "a round trip across a print pays out at most what it took");
}

// --- reachability ---

// MV-RC-218a: an OTC round trip across a print can sell back all its FT.
rule rcMvAnOtcRoundTripAcrossAPrintCanSellBackAllItsFtAtOnePass(env e, bytes32 ccy, uint256 usdIn,
    uint256 printRate) {
    address gate = _OtcSlice.rateSourceOf(ccy);
    mathint rateBefore = ghostOgCvlRate256[gate][ccy];

    uint256 filledIn;
    uint256 ftOut;
    filledIn, ftOut = _OtcSlice.tryForward(e, ccy, usdIn);

    ghostOgCvlRate256[gate][ccy] = printRate;

    uint256 filledBack;
    uint256 usdcOut;
    filledBack, usdcOut = _OtcSlice.tryReverse(e, ccy, ftOut);

    mathint move = printRate > rateBefore ? printRate - rateBefore : rateBefore - printRate;
    satisfy(move > 0 && move * 10000 <= rateBefore * 2500 && ftOut > 0 && filledBack == ftOut,
        "a round trip across a print can sell all its FT back");
}
