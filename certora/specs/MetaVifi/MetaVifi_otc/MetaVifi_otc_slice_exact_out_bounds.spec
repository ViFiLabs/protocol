// What an exact-out reverse fill takes and pays, and the fee split. Own file: by topic only; it could join otc_slice.

import "../../shared/math.spec";
import "../../shared/tokens/erc20.spec";
import "../../oracle/OracleGate/setup/OracleGate_cvl.spec";
import "../setup/otc/MetaVifi_otc_slice_definitions.spec";

// --- unit_tests ---

// MV-UT-164: an exact-out reverse fill takes in at most the fiat its hub can pay for at the fill rate.
// NOTE: The fill rate is the reverse fill's clearing price, read after the fill, whose observer sets the block's.
rule utMvAnExactOutReverseFillTakesNoMoreFiatThanItsHubCanPayFor(env e, bytes32 ccy, uint256 target) {
    mathint hubBefore = _OtcSlice.hUOf(ccy);

    uint256 filled;
    uint256 otcUsdc;
    filled, otcUsdc = _OtcSlice.tryReverseExactOut(e, ccy, target);

    mathint p = _OtcSlice.reversePriceOf(ccy);
    assert(filled * 1000000 <= hubBefore * p, "the fiat taken in stays within what the hub's dollars buy");
}

// MV-UT-166: an exact-out reverse fill pays at most the gross dollars its fiat buys at the fill rate.
// NOTE: The fill rate is the reverse fill's clearing price, read after the fill, whose observer sets the block's.
rule utMvAnExactOutReverseFillPaysAtMostWhatItsFiatBuys(env e, bytes32 ccy, uint256 target) {
    mathint feeBooksBefore = _OtcSlice.qUOf(ccy) + _OtcSlice.bUOf(ccy);

    uint256 filled;
    uint256 otcUsdc;
    filled, otcUsdc = _OtcSlice.tryReverseExactOut(e, ccy, target);

    mathint p = _OtcSlice.reversePriceOf(ccy);
    mathint gross = otcUsdc + _OtcSlice.qUOf(ccy) + _OtcSlice.bUOf(ccy) - feeBooksBefore;
    assert(gross * p <= filled * 1000000, "the payout plus its fee never tops the fiat taken at the fill rate");
}

// MV-UT-167: a forward fill gives the vault's fee book its share of the fee and the Guarantors' book the rest.
rule utMvAForwardFillSplitsItsFeeBetweenTheVaultAndTheGuarantors(env e, method f, bytes32 ccy, uint256 amount)
filtered {
    f -> f.selector == sig:tryForward(bytes32, uint256).selector
        || f.selector == sig:tryForwardExactOut(bytes32, uint256).selector
} {
    mathint gamma = _OtcSlice.gammaOf(ccy);
    mathint alphaBps = _OtcSlice.alphaBpsOf(ccy);
    mathint totalShares = ghostOtcSliceShares256[_OtcSlice.ssammHookOf(ccy)];
    mathint vaultBookBefore = _OtcSlice.qUOf(ccy);
    mathint guarantorBookBefore = _OtcSlice.bUOf(ccy);

    uint256 filled;
    uint256 out;
    filled, out = otcSliceFill(f, e, ccy, amount);

    mathint fee = (filled * gamma + 999999999999999999) / 1000000000000000000;
    mathint live = totalShares > 1000 ? totalShares - 1000 : 0;
    mathint vaultShare = live == 0 ? fee : fee * alphaBps / 10000;
    assert(_OtcSlice.qUOf(ccy) == vaultBookBefore + vaultShare, "the vault's book gains its floored part of the fee");
    assert(_OtcSlice.bUOf(ccy) == guarantorBookBefore + fee - vaultShare,
        "the Guarantors' book gains what is left of the fee");
}
