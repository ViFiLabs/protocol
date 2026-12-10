// A round trip across any print in one block pays out at most the USDC it took. Own file: its clips answer free.

import "../../shared/math.spec";
import "../../shared/tokens/erc20.spec";
import "../../oracle/OracleGate/setup/OracleGate_cvl.spec";
import "../setup/otc/MetaVifi_otc_slice_definitions_free_clip.spec";

// MV-UT-141d: an OTC round trip across any print in the same block pays out no more USDC than it took.
// NOTE: Each leg fills any amount up to the one it asks, its clip answered free; the core lists one currency.
rule utMvAnOtcRoundTripAcrossAnyPrintPaysOutNoMoreThanItTook(env e, bytes32 ccy, uint256 usdIn, uint256 printRate) {
    otcSliceScene(ccy);
    address gate = _OtcSlice.rateSourceOf(ccy);

    uint256 filledIn;
    uint256 ftOut;
    filledIn, ftOut = _OtcSlice.tryForward(e, ccy, usdIn);

    ghostOgCvlRate256[gate][ccy] = printRate;

    uint256 filledBack;
    uint256 usdcOut;
    filledBack, usdcOut = _OtcSlice.tryReverse(e, ccy, ftOut);

    assert(usdcOut <= filledIn, "a round trip across any print pays out at most what it took");
}
