// A forward fill's FT per net dollar against the mint price and the exit mark. Own file: its harness adds a view.

import "../../shared/math.spec";
import "../../shared/tokens/erc20.spec";
import "../../oracle/OracleGate/setup/OracleGate_cvl.spec";
import "../setup/otc/MetaVifi_otc_slice_definitions_fill_rate.spec";

// The fill's own outputs, the USDC filled and the FT delivered, read against the prices the fill weighs, each read
// before the call; the net dollars are the USDC filled less the fill's fee.

// --- high_level ---

// MV-HL-291: a forward fill's FT per net dollar is 0 to 10 bps under mint price.
// UNSAFE: a core with a second listed currency is not checked; we lose that core
rule hlMvAForwardFillGivesFtPerNetDollarWithinOneBandUnderTheMintPrice(env e, bytes32 ccy, uint256 usdIn) {
    mathint mint = _OtcSlice.mintPriceOf(ccy);
    mathint gamma = _OtcSlice.gammaOf(ccy);

    uint256 filled;
    uint256 ftOut;
    filled, ftOut = _OtcSlice.tryForward(e, ccy, usdIn);

    mathint net = otcForwardNetWadCVL(filled, gamma);
    assert(filled > 0 => ftOut * 10^18 <= net * mint, "a fill gives no more FT per net dollar than the mint");
    assert(filled > 0 => (ftOut + 1) * 10^18 * (OTC_BPS() + OTC_TAU_BPS()) > net * mint * OTC_BPS(),
        "a fill gives at most one band under the mint price");
}

// MV-HL-292: a forward fill gives no more FT per net dollar than the live street price.
// UNSAFE: a core with a second listed currency is not checked; we lose that core
rule hlMvAForwardFillGivesNoMoreFtPerNetDollarThanTheExitMark(env e, bytes32 ccy, uint256 usdIn) {
    mathint exitMark = _OtcSlice.liveStreetPriceOf(ccy);
    mathint gamma = _OtcSlice.gammaOf(ccy);

    uint256 filled;
    uint256 ftOut;
    filled, ftOut = _OtcSlice.tryForward(e, ccy, usdIn);

    mathint net = otcForwardNetWadCVL(filled, gamma);
    assert(filled > 0 => ftOut * 10^18 <= net * exitMark, "a fill's FT per net dollar stays within the exit");
}
