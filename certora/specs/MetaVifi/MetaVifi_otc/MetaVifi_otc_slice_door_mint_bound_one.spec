// At one pass per loop, a forward fill's price against the mint price. Own file: by topic only; its conf sets the loop bound.

import "../../shared/math.spec";
import "../../shared/tokens/erc20.spec";
import "../../oracle/OracleGate/setup/OracleGate_cvl.spec";
import "../setup/otc/MetaVifi_otc_slice_definitions_door_mint.spec";

// The forward fill's clearing price against the mint price at one pass per loop: the mint pair's statements on
// their own scene, read with every loop of the fill at one pass, so a job ends on its own asserts.

// --- high_level ---

// MV-HL-282a: one currency listed, a forward fill clears at most 10 bps under the mint price.
// UNSAFE: a second listed currency and a clip measured more than once are not checked
rule hlMvAForwardFillClearsAtNoLessThanTheMintPriceLessOneBandAtOnePass(env e, bytes32 ccy, uint256 usdIn) {
    uint256 filled;
    uint256 ftOut;
    filled, ftOut = _OtcSlice.tryForward(e, ccy, usdIn);

    mathint p = _OtcSlice.forwardPriceOf(ccy);
    mathint mint = _OtcSlice.mintPriceOf(ccy);
    assert(filled > 0 => p * (OTC_BPS() + OTC_TAU_BPS()) >= mint * OTC_BPS(),
        "the fill's price is at most one band under the mint price");
}

// --- reachability ---

// MV-RC-216a: with one listed currency, a forward fill can clear under the mint price.
rule rcMvAForwardFillCanClearUnderTheMintPriceAtOnePass(env e, bytes32 ccy, uint256 usdIn) {
    otcBandScene(ccy);

    uint256 filled;
    uint256 ftOut;
    filled, ftOut = _OtcSlice.tryForward(e, ccy, usdIn);

    satisfy(filled > 0 && _OtcSlice.forwardPriceOf(ccy) < _OtcSlice.mintPriceOf(ccy),
        "a forward fill can clear below the mint price");
}
