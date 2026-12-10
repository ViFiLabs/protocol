// A forward fill's delivery at its door's clearing price. Own file: its fill carries the band, a big run apart.

import "../../shared/math.spec";
import "../../shared/tokens/erc20.spec";
import "../../oracle/OracleGate/setup/OracleGate_cvl.spec";
import "../setup/otc/MetaVifi_otc_slice_definitions.spec";

// --- unit_tests ---

// MV-UT-192: a forward fill delivers its net dollars' worth of fiat at its clearing price, rounded down.
rule utMvAForwardFillDeliversAtItsDoorsClearingPrice(env e, bytes32 ccy, uint256 usdIn) {
    mathint gamma = _OtcSlice.gammaOf(ccy);

    uint256 filled;
    uint256 ftOut;
    filled, ftOut = _OtcSlice.tryForward(e, ccy, usdIn);

    mathint p = _OtcSlice.forwardPriceOf(ccy);
    mathint fee = (filled * gamma + 999999999999999999) / 1000000000000000000;
    assert(filled > 0 => ftOut == (filled - fee) * 1000000000000 * p / 1000000000000000000,
        "the fiat out is the net USDC at the door's price, floored");
}

// --- reachability ---

// MV-RC-265: a forward fill can fill where its net dollars buy part of a unit of fiat, which the floor drops.
// NOTE: The delivery rule asserts under filled > 0; this reach shows that guard true with a remainder to drop.
rule rcMvAForwardFillCanDeliverAFractionOfAUnitRoundedDown(env e, bytes32 ccy, uint256 usdIn) {
    mathint gamma = _OtcSlice.gammaOf(ccy);

    uint256 filled;
    uint256 ftOut;
    filled, ftOut = _OtcSlice.tryForward(e, ccy, usdIn);

    mathint p = _OtcSlice.forwardPriceOf(ccy);
    mathint fee = (filled * gamma + 999999999999999999) / 1000000000000000000;
    satisfy(filled > 0 && (filled - fee) * 1000000000000 * p % 1000000000000000000 != 0,
        "a forward fill leaves a fraction of a unit for the floor to drop");
}
