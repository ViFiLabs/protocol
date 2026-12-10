// With one listed currency, a forward fill can clear under the mint price. Own file: band and mint price definitions shared with its twin.

import "../../shared/math.spec";
import "../../shared/tokens/erc20.spec";
import "../../oracle/OracleGate/setup/OracleGate_cvl.spec";
import "../setup/otc/MetaVifi_otc_slice_definitions_door_mint.spec";

// The forward fill's clearing price against the mint price, as OtcLib._quote sets it: never under the mint price by
// more than the band the block's street price keeps to the live one, and under it when the block's price is.

// --- reachability ---

// MV-RC-216: with one listed currency, a forward fill can clear under the mint price, at the block's price.
rule rcMvAForwardFillCanClearUnderTheMintPrice(env e, bytes32 ccy, uint256 usdIn) {
    otcBandScene(ccy);

    uint256 filled;
    uint256 ftOut;
    filled, ftOut = _OtcSlice.tryForward(e, ccy, usdIn);

    satisfy(filled > 0 && _OtcSlice.forwardPriceOf(ccy) < _OtcSlice.mintPriceOf(ccy),
        "a forward fill can clear below the mint price");
}
