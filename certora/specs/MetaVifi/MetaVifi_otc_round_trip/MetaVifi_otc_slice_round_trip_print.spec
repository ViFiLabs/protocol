// A round trip over one print in one block pays out no more USDC than it took. Own file: by topic only; it could join otc_slice.

import "../../shared/math.spec";
import "../../shared/tokens/erc20.spec";
import "../../oracle/OracleGate/setup/OracleGate_cvl.spec";
import "../setup/otc/MetaVifi_otc_slice_definitions.spec";

// MV-HL-251: a full OTC round trip across one print within 25% never gains USDC.
// NOTE: One print moves the model's rate within the widest band, in one block.
// UNSAFE: a print within 25%, all the FT sold back; we lose larger prints and part sales
rule hlMvAnOtcRoundTripAcrossAPrintPaysOutNoMoreThanItTook(env e, bytes32 ccy, uint256 usdIn, uint256 printRate) {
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
        "a round trip across one print pays out at most the USDC it took");
}

// MV-RC-218: a same-block round trip across one print can sell back all the FT it bought.
rule rcMvAnOtcRoundTripAcrossAPrintCanSellBackAllItsFt(env e, bytes32 ccy, uint256 usdIn, uint256 printRate) {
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
