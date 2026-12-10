// What the OTC desk's four fills keep, book and refuse. Own file: by topic only; the desk's other files could join it.

import "../../shared/math.spec";
import "../../shared/tokens/erc20.spec";
import "../../oracle/OracleGate/setup/OracleGate_cvl.spec";
import "../setup/otc/MetaVifi_otc_slice_definitions.spec";

// GenesisMath.construct runs the library's own body here: its shared summary returns a memory struct, and with it in
// the scene the forward fill does not complete.

// --- unit_tests ---

// MV-UT-27: a forward fill keeps both supplies and the pool's RT book, booking exactly its USDC in and FT out.
// NOTE: Its USDC goes to the hub and the two fee books; its FT leaves the parked fiat.
rule utMvForwardFillBooksExactlyItsFill(env e, bytes32 ccy, uint256 usdIn) {
    address ft = _OtcSlice.fiatTokenOf(ccy);
    address rt = _OtcSlice.redemptionTokenOf(ccy);
    mathint ftSupplyBefore = ghostERC20TotalSupply256[ft];
    mathint rtSupplyBefore = ghostERC20TotalSupply256[rt];
    mathint xRBefore = _OtcSlice.xROf(ccy);
    mathint booksBefore = _OtcSlice.hUOf(ccy) + _OtcSlice.qUOf(ccy) + _OtcSlice.bUOf(ccy);
    mathint zFBefore = _OtcSlice.zFOf(ccy);

    uint256 filled;
    uint256 ftOut;
    filled, ftOut = _OtcSlice.tryForward(e, ccy, usdIn);

    assert(ghostERC20TotalSupply256[ft] == ftSupplyBefore && ghostERC20TotalSupply256[rt] == rtSupplyBefore
        && _OtcSlice.xROf(ccy) == xRBefore, "a forward fill keeps both supplies and the pool's redemption book");
    assert(_OtcSlice.hUOf(ccy) + _OtcSlice.qUOf(ccy) + _OtcSlice.bUOf(ccy) == booksBefore + filled,
        "a forward fill raises the hub and the fee books by exactly the USDC it fills");
    assert(_OtcSlice.zFOf(ccy) == zFBefore - ftOut,
        "a forward fill lowers the parked fiat by exactly what it delivers");
}

// MV-UT-28: a reverse fill keeps both supplies and the pool's RT book, booking exactly its FT in and USDC out.
// NOTE: Its FT goes to the parked fiat; its USDC leaves the hub and the two fee books.
rule utMvReverseFillBooksExactlyItsFill(env e, bytes32 ccy, uint256 fiatIn) {
    address ft = _OtcSlice.fiatTokenOf(ccy);
    address rt = _OtcSlice.redemptionTokenOf(ccy);
    mathint ftSupplyBefore = ghostERC20TotalSupply256[ft];
    mathint rtSupplyBefore = ghostERC20TotalSupply256[rt];
    mathint xRBefore = _OtcSlice.xROf(ccy);
    mathint booksBefore = _OtcSlice.hUOf(ccy) + _OtcSlice.qUOf(ccy) + _OtcSlice.bUOf(ccy);
    mathint zFBefore = _OtcSlice.zFOf(ccy);

    uint256 filled;
    uint256 usdcOut;
    filled, usdcOut = _OtcSlice.tryReverse(e, ccy, fiatIn);

    assert(ghostERC20TotalSupply256[ft] == ftSupplyBefore && ghostERC20TotalSupply256[rt] == rtSupplyBefore
        && _OtcSlice.xROf(ccy) == xRBefore, "a reverse fill keeps both supplies and the pool's redemption book");
    assert(_OtcSlice.zFOf(ccy) == zFBefore + filled, "a reverse fill raises the parked fiat by exactly what it fills");
    assert(_OtcSlice.hUOf(ccy) + _OtcSlice.qUOf(ccy) + _OtcSlice.bUOf(ccy) == booksBefore - usdcOut,
        "a reverse fill lowers the hub and the fee books by exactly the USDC it pays");
}

// MV-UT-29: on a stale rate none of the four fills fills anything or moves a book.
rule utMvAStaleRateFillsNothing(env e, method f, bytes32 ccy, uint256 amount)
filtered { f -> OTC_SLICE_FILL(f) } {
    require(ogIsStaleCVL(_OtcSlice.rateSourceOf(ccy), ccy, e), "SCOPE: the currency's rate is stale at the call");
    mathint zFBefore = _OtcSlice.zFOf(ccy);
    mathint hUBefore = _OtcSlice.hUOf(ccy);
    mathint qUBefore = _OtcSlice.qUOf(ccy);
    mathint bUBefore = _OtcSlice.bUOf(ccy);
    mathint rentBefore = _OtcSlice.rentPerShareOf(ccy);

    uint256 filled;
    uint256 out;
    filled, out = otcSliceFill(f, e, ccy, amount);

    assert(filled == 0 && out == 0, "on a stale rate a fill fills nothing");
    assert(_OtcSlice.zFOf(ccy) == zFBefore && _OtcSlice.hUOf(ccy) == hUBefore && _OtcSlice.qUOf(ccy) == qUBefore
        && _OtcSlice.bUOf(ccy) == bUBefore && _OtcSlice.rentPerShareOf(ccy) == rentBefore,
        "on a stale rate a fill moves no book");
}

// MV-UT-30: an exact-out forward fill books like exact-in, delivers at most its target, the rest staying parked.
rule utMvForwardExactOutFillReturnsItsExcess(env e, bytes32 ccy, uint256 target) {
    address ft = _OtcSlice.fiatTokenOf(ccy);
    address rt = _OtcSlice.redemptionTokenOf(ccy);
    mathint ftSupplyBefore = ghostERC20TotalSupply256[ft];
    mathint rtSupplyBefore = ghostERC20TotalSupply256[rt];
    mathint xRBefore = _OtcSlice.xROf(ccy);
    mathint booksBefore = _OtcSlice.hUOf(ccy) + _OtcSlice.qUOf(ccy) + _OtcSlice.bUOf(ccy);
    mathint zFBefore = _OtcSlice.zFOf(ccy);

    uint256 filled;
    uint256 otcFt;
    filled, otcFt = _OtcSlice.tryForwardExactOut(e, ccy, target);

    assert(ghostERC20TotalSupply256[ft] == ftSupplyBefore && ghostERC20TotalSupply256[rt] == rtSupplyBefore
        && _OtcSlice.xROf(ccy) == xRBefore,
        "an exact-out forward fill keeps both supplies and the pool's redemption book");
    assert(_OtcSlice.hUOf(ccy) + _OtcSlice.qUOf(ccy) + _OtcSlice.bUOf(ccy) == booksBefore + filled,
        "an exact-out forward fill raises the hub and the fee books by exactly the USDC it fills");
    assert(_OtcSlice.zFOf(ccy) == zFBefore - otcFt && otcFt <= target,
        "an exact-out forward fill lowers the parked fiat by exactly what it delivers, at most its target");
}

// MV-UT-31: an exact-out reverse fill books like exact-in, pays at most its target, the rest staying in the hub.
rule utMvReverseExactOutFillReturnsItsExcess(env e, bytes32 ccy, uint256 target) {
    address ft = _OtcSlice.fiatTokenOf(ccy);
    address rt = _OtcSlice.redemptionTokenOf(ccy);
    mathint ftSupplyBefore = ghostERC20TotalSupply256[ft];
    mathint rtSupplyBefore = ghostERC20TotalSupply256[rt];
    mathint xRBefore = _OtcSlice.xROf(ccy);
    mathint booksBefore = _OtcSlice.hUOf(ccy) + _OtcSlice.qUOf(ccy) + _OtcSlice.bUOf(ccy);
    mathint zFBefore = _OtcSlice.zFOf(ccy);

    uint256 filled;
    uint256 otcUsdc;
    filled, otcUsdc = _OtcSlice.tryReverseExactOut(e, ccy, target);

    assert(ghostERC20TotalSupply256[ft] == ftSupplyBefore && ghostERC20TotalSupply256[rt] == rtSupplyBefore
        && _OtcSlice.xROf(ccy) == xRBefore,
        "an exact-out reverse fill keeps both supplies and the pool's redemption book");
    assert(_OtcSlice.zFOf(ccy) == zFBefore + filled,
        "an exact-out reverse fill raises the parked fiat by exactly what it fills");
    assert(_OtcSlice.hUOf(ccy) + _OtcSlice.qUOf(ccy) + _OtcSlice.bUOf(ccy) == booksBefore - otcUsdc
        && otcUsdc <= target,
        "an exact-out reverse fill lowers the hub and the fee books by exactly the USDC it pays, at most its target");
}

// MV-UT-32: a forward fill that fills leaves the parked fiat at or above the level the fill holds back.
// NOTE: The held level is read after the fill: it is held at the fill's price, which the fill's observer sets.
rule utMvForwardFillKeepsTheParkedFiatOverItsFloor(env e, bytes32 ccy, uint256 usdIn) {
    uint256 filled;
    uint256 ftOut;
    filled, ftOut = _OtcSlice.tryForward(e, ccy, usdIn);

    mathint held = _OtcSlice.forwardHeldOf(ccy);
    assert(filled > 0 => _OtcSlice.zFOf(ccy) >= held,
        "a forward fill leaves the parked fiat at or above its held level");
}

// MV-UT-33: the rent index gains exactly the Guarantors' cut of a forward fill's fee, over the live shares.
rule utMvForwardFillAccruesTheGuarantorsShare(env e, bytes32 ccy, uint256 usdIn) {
    mathint gamma = _OtcSlice.gammaOf(ccy);
    mathint alphaBps = _OtcSlice.alphaBpsOf(ccy);
    mathint totalShares = ghostOtcSliceShares256[_OtcSlice.ssammHookOf(ccy)];
    mathint rentBefore = _OtcSlice.rentPerShareOf(ccy);

    uint256 filled;
    uint256 ftOut;
    filled, ftOut = _OtcSlice.tryForward(e, ccy, usdIn);

    mathint fee = (filled * gamma + 999999999999999999) / 1000000000000000000;
    mathint live = totalShares > 1000 ? totalShares - 1000 : 0;
    mathint vaultShare = live == 0 ? fee : fee * alphaBps / 10000;
    mathint guarantorShare = fee - vaultShare;
    mathint accrued = guarantorShare == 0 ? 0 : guarantorShare * 1000000000000 * 1000000000000000000 / live;
    assert(_OtcSlice.rentPerShareOf(ccy) == rentBefore + accrued,
        "a forward fill raises the rent index by exactly the Guarantors' share of its fee per live share");
}

// --- unit_tests ---

// MV-UT-46: a reverse fill lowers the hub by exactly the gross dollars its fiat buys, rounded down.
// NOTE: Its fiat is priced at the reverse fill's clearing price, read after the fill, whose observer sets the block's.
rule utMvReverseFillLowersTheHubByItsGrossDollars(env e, bytes32 ccy, uint256 fiatIn) {
    mathint hubBefore = _OtcSlice.hUOf(ccy);

    uint256 filled;
    uint256 usdcOut;
    filled, usdcOut = _OtcSlice.tryReverse(e, ccy, fiatIn);

    mathint p = _OtcSlice.reversePriceOf(ccy);
    assert(filled > 0 => hubBefore - _OtcSlice.hUOf(ccy) == filled * 1000000000000000000 / p / 1000000000000,
        "the hub pays out the fill's floored gross, its fee included");
}

// MV-UT-49: each fill raises the vault's and the Guarantors' fee books by exactly its fee, rounded up.
// NOTE: A reverse fill's gross is priced at its clearing price, read after the fill.
rule utMvAFillRaisesTheFeeBooksByExactlyItsFee(env e, method f, bytes32 ccy, uint256 amount)
filtered { f -> OTC_SLICE_FILL(f) } {
    mathint gamma = _OtcSlice.gammaOf(ccy);
    mathint feeBooksBefore = _OtcSlice.qUOf(ccy) + _OtcSlice.bUOf(ccy);

    uint256 filled;
    uint256 out;
    filled, out = otcSliceFill(f, e, ccy, amount);

    mathint p = _OtcSlice.reversePriceOf(ccy);
    bool forward = f.selector == sig:tryForward(bytes32, uint256).selector
        || f.selector == sig:tryForwardExactOut(bytes32, uint256).selector;
    mathint filledM = filled;
    mathint charged = forward ? filledM : (filledM > 0 ? filledM * 1000000000000000000 / p / 1000000000000 : 0);
    mathint fee = (charged * gamma + 999999999999999999) / 1000000000000000000;
    assert(_OtcSlice.qUOf(ccy) + _OtcSlice.bUOf(ccy) == feeBooksBefore + fee,
        "the two fee books gain the fill's fee, taken upward on its gross");
}
