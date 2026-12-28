// What the OTC desk's four fills keep, book and refuse. Own file: by topic only; the desk's other files could join it.

import "../../shared/math.spec";
import "../../shared/tokens/erc20.spec";
import "../../oracle/OracleGate/setup/OracleGate_cvl.spec";
import "../setup/otc/MetaVifi_otc_slice_definitions.spec";

// GenesisMath.construct runs the library's own body here: its shared summary returns a memory struct, and with it in
// the scene the forward fill does not complete.

// --- high_level ---

// MV-HL-172: a forward fill raises hub plus fee books by exactly the USDC it fills.
rule hlMvForwardFillBooksExactlyItsFill(env e, bytes32 ccy, uint256 usdIn) {
    mathint booksBefore = _OtcSlice.hUOf(ccy) + _OtcSlice.qUOf(ccy) + _OtcSlice.bUOf(ccy);

    uint256 filled;
    uint256 ftOut;
    filled, ftOut = _OtcSlice.tryForward(e, ccy, usdIn);

    assert(_OtcSlice.hUOf(ccy) + _OtcSlice.qUOf(ccy) + _OtcSlice.bUOf(ccy) == booksBefore + filled,
        "a forward fill raises the hub and the fee books by exactly the USDC it fills");
}

// MV-HL-172a: a forward fill keeps the FT and RT supplies and the pool's RT book.
rule hlMvAForwardFillKeepsBothSuppliesAndThePoolsRtBook(env e, bytes32 ccy, uint256 usdIn) {
    address ft = _OtcSlice.fiatTokenOf(ccy);
    address rt = _OtcSlice.redemptionTokenOf(ccy);
    mathint ftSupplyBefore = ghostERC20TotalSupply256[ft];
    mathint rtSupplyBefore = ghostERC20TotalSupply256[rt];
    mathint xRBefore = _OtcSlice.xROf(ccy);

    uint256 filled;
    uint256 ftOut;
    filled, ftOut = _OtcSlice.tryForward(e, ccy, usdIn);

    assert(ghostERC20TotalSupply256[ft] == ftSupplyBefore && ghostERC20TotalSupply256[rt] == rtSupplyBefore
        && _OtcSlice.xROf(ccy) == xRBefore, "a forward fill keeps both supplies and the pool's redemption book");
}

// MV-HL-172b: a forward fill lowers the parked fiat by exactly the FT it delivers.
rule hlMvAForwardFillLowersTheParkedFiatByWhatItDelivers(env e, bytes32 ccy, uint256 usdIn) {
    mathint zFBefore = _OtcSlice.zFOf(ccy);

    uint256 filled;
    uint256 ftOut;
    filled, ftOut = _OtcSlice.tryForward(e, ccy, usdIn);

    assert(_OtcSlice.zFOf(ccy) == zFBefore - ftOut,
        "a forward fill lowers the parked fiat by exactly what it delivers");
}

// MV-HL-173: a reverse fill lowers hub plus fee books by exactly the USDC it pays.
rule hlMvReverseFillBooksExactlyItsFill(env e, bytes32 ccy, uint256 fiatIn) {
    mathint booksBefore = _OtcSlice.hUOf(ccy) + _OtcSlice.qUOf(ccy) + _OtcSlice.bUOf(ccy);

    uint256 filled;
    uint256 usdcOut;
    filled, usdcOut = _OtcSlice.tryReverse(e, ccy, fiatIn);

    assert(_OtcSlice.hUOf(ccy) + _OtcSlice.qUOf(ccy) + _OtcSlice.bUOf(ccy) == booksBefore - usdcOut,
        "a reverse fill lowers the hub and the fee books by exactly the USDC it pays");
}

// MV-HL-173a: a reverse fill keeps the FT and RT supplies and the pool's RT book.
rule hlMvAReverseFillKeepsBothSuppliesAndThePoolsRtBook(env e, bytes32 ccy, uint256 fiatIn) {
    address ft = _OtcSlice.fiatTokenOf(ccy);
    address rt = _OtcSlice.redemptionTokenOf(ccy);
    mathint ftSupplyBefore = ghostERC20TotalSupply256[ft];
    mathint rtSupplyBefore = ghostERC20TotalSupply256[rt];
    mathint xRBefore = _OtcSlice.xROf(ccy);

    uint256 filled;
    uint256 usdcOut;
    filled, usdcOut = _OtcSlice.tryReverse(e, ccy, fiatIn);

    assert(ghostERC20TotalSupply256[ft] == ftSupplyBefore && ghostERC20TotalSupply256[rt] == rtSupplyBefore
        && _OtcSlice.xROf(ccy) == xRBefore, "a reverse fill keeps both supplies and the pool's redemption book");
}

// MV-HL-173b: a reverse fill raises the parked fiat by exactly the FT it fills.
rule hlMvAReverseFillRaisesTheParkedFiatByWhatItFills(env e, bytes32 ccy, uint256 fiatIn) {
    mathint zFBefore = _OtcSlice.zFOf(ccy);

    uint256 filled;
    uint256 usdcOut;
    filled, usdcOut = _OtcSlice.tryReverse(e, ccy, fiatIn);

    assert(_OtcSlice.zFOf(ccy) == zFBefore + filled, "a reverse fill raises the parked fiat by exactly what it fills");
}

// MV-HL-174: on a stale rate none of the four fills fills anything or moves a book.
// NOTE: The found runs' start is not real: FT sits at a precompile's address, the gate at 0x0. In most the stale rate
// stops the fill; in two, one at each exact-out fill, the desk's price is 0 and stops it first.
// UNSAFE: the examples have the FT and the rate gate at impossible addresses; we lose real ones
rule hlMvAStaleRateFillsNothing(env e, method f, bytes32 ccy, uint256 amount)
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

// MV-HL-175: an exact-out forward fill delivers at most its target, all out of the parked fiat.
rule hlMvForwardExactOutFillReturnsItsExcess(env e, bytes32 ccy, uint256 target) {
    mathint zFBefore = _OtcSlice.zFOf(ccy);

    uint256 filled;
    uint256 otcFt;
    filled, otcFt = _OtcSlice.tryForwardExactOut(e, ccy, target);

    assert(_OtcSlice.zFOf(ccy) == zFBefore - otcFt && otcFt <= target,
        "an exact-out forward fill lowers the parked fiat by exactly what it delivers, at most its target");
}

// MV-HL-175a: an exact-out forward fill keeps the FT and RT supplies and the pool's RT book.
rule hlMvAnExactOutForwardFillKeepsBothSuppliesAndThePoolsRtBook(env e, bytes32 ccy, uint256 target) {
    address ft = _OtcSlice.fiatTokenOf(ccy);
    address rt = _OtcSlice.redemptionTokenOf(ccy);
    mathint ftSupplyBefore = ghostERC20TotalSupply256[ft];
    mathint rtSupplyBefore = ghostERC20TotalSupply256[rt];
    mathint xRBefore = _OtcSlice.xROf(ccy);

    uint256 filled;
    uint256 otcFt;
    filled, otcFt = _OtcSlice.tryForwardExactOut(e, ccy, target);

    assert(ghostERC20TotalSupply256[ft] == ftSupplyBefore && ghostERC20TotalSupply256[rt] == rtSupplyBefore
        && _OtcSlice.xROf(ccy) == xRBefore,
        "an exact-out forward fill keeps both supplies and the pool's redemption book");
}

// MV-HL-175b: an exact-out forward fill raises hub plus fee books by exactly the USDC it fills.
rule hlMvAnExactOutForwardFillRaisesTheHubAndFeeBooksByItsFill(env e, bytes32 ccy, uint256 target) {
    mathint booksBefore = _OtcSlice.hUOf(ccy) + _OtcSlice.qUOf(ccy) + _OtcSlice.bUOf(ccy);

    uint256 filled;
    uint256 otcFt;
    filled, otcFt = _OtcSlice.tryForwardExactOut(e, ccy, target);

    assert(_OtcSlice.hUOf(ccy) + _OtcSlice.qUOf(ccy) + _OtcSlice.bUOf(ccy) == booksBefore + filled,
        "an exact-out forward fill raises the hub and the fee books by exactly the USDC it fills");
}

// MV-HL-176: an exact-out reverse fill pays at most its target, all from hub plus fee books.
rule hlMvReverseExactOutFillReturnsItsExcess(env e, bytes32 ccy, uint256 target) {
    mathint booksBefore = _OtcSlice.hUOf(ccy) + _OtcSlice.qUOf(ccy) + _OtcSlice.bUOf(ccy);

    uint256 filled;
    uint256 otcUsdc;
    filled, otcUsdc = _OtcSlice.tryReverseExactOut(e, ccy, target);

    assert(_OtcSlice.hUOf(ccy) + _OtcSlice.qUOf(ccy) + _OtcSlice.bUOf(ccy) == booksBefore - otcUsdc
        && otcUsdc <= target,
        "an exact-out reverse fill lowers the hub and the fee books by exactly the USDC it pays, at most its target");
}

// MV-HL-176a: an exact-out reverse fill keeps the FT and RT supplies and the pool's RT book.
rule hlMvAnExactOutReverseFillKeepsBothSuppliesAndThePoolsRtBook(env e, bytes32 ccy, uint256 target) {
    address ft = _OtcSlice.fiatTokenOf(ccy);
    address rt = _OtcSlice.redemptionTokenOf(ccy);
    mathint ftSupplyBefore = ghostERC20TotalSupply256[ft];
    mathint rtSupplyBefore = ghostERC20TotalSupply256[rt];
    mathint xRBefore = _OtcSlice.xROf(ccy);

    uint256 filled;
    uint256 otcUsdc;
    filled, otcUsdc = _OtcSlice.tryReverseExactOut(e, ccy, target);

    assert(ghostERC20TotalSupply256[ft] == ftSupplyBefore && ghostERC20TotalSupply256[rt] == rtSupplyBefore
        && _OtcSlice.xROf(ccy) == xRBefore,
        "an exact-out reverse fill keeps both supplies and the pool's redemption book");
}

// MV-HL-176b: an exact-out reverse fill raises the parked fiat by exactly the FT it fills.
rule hlMvAnExactOutReverseFillRaisesTheParkedFiatByWhatItFills(env e, bytes32 ccy, uint256 target) {
    mathint zFBefore = _OtcSlice.zFOf(ccy);

    uint256 filled;
    uint256 otcUsdc;
    filled, otcUsdc = _OtcSlice.tryReverseExactOut(e, ccy, target);

    assert(_OtcSlice.zFOf(ccy) == zFBefore + filled,
        "an exact-out reverse fill raises the parked fiat by exactly what it fills");
}

// MV-HL-177: a nonzero forward fill leaves parked fiat at or above the level it holds back.
// NOTE: The held level is read after the fill: it is held at the fill's price, which the fill's observer sets.
rule hlMvForwardFillKeepsTheParkedFiatOverItsFloor(env e, bytes32 ccy, uint256 usdIn) {
    uint256 filled;
    uint256 ftOut;
    filled, ftOut = _OtcSlice.tryForward(e, ccy, usdIn);

    mathint held = _OtcSlice.forwardHeldOf(ccy);
    assert(filled > 0 => _OtcSlice.zFOf(ccy) >= held,
        "a forward fill leaves the parked fiat at or above its held level");
}

// MV-HL-178: forward fills raise the rent index by exactly the Guarantors' fee cut per live share.
rule hlMvForwardFillAccruesTheGuarantorsShare(env e, bytes32 ccy, uint256 usdIn) {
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

// MV-HL-183: a reverse fill lowers the hub by exactly its fiat's gross dollars, rounded down.
// NOTE: Its fiat is priced at the reverse fill's clearing price, read after the fill, whose observer sets the block's.
rule hlMvReverseFillLowersTheHubByItsGrossDollars(env e, bytes32 ccy, uint256 fiatIn) {
    mathint hubBefore = _OtcSlice.hUOf(ccy);

    uint256 filled;
    uint256 usdcOut;
    filled, usdcOut = _OtcSlice.tryReverse(e, ccy, fiatIn);

    mathint p = _OtcSlice.reversePriceOf(ccy);
    assert(filled > 0 => hubBefore - _OtcSlice.hUOf(ccy) == filled * 1000000000000000000 / p / 1000000000000,
        "the hub pays out the fill's floored gross, its fee included");
}

// MV-HL-186: each fill raises the two fee books together by exactly its fee, rounded up.
// NOTE: A reverse fill's gross is priced at its clearing price, read after the fill.
rule hlMvAFillRaisesTheFeeBooksByExactlyItsFee(env e, method f, bytes32 ccy, uint256 amount)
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

// MV-HL-187: none of the desk's four fills lowers the currency's rent index.
rule hlMvAFillNeverLowersTheRentIndex(env e, method f, bytes32 ccy, uint256 amount)
filtered { f -> OTC_SLICE_FILL(f) } {
    mathint rentBefore = _OtcSlice.rentPerShareOf(ccy);

    uint256 filled;
    uint256 out;
    filled, out = otcSliceFill(f, e, ccy, amount);

    assert(_OtcSlice.rentPerShareOf(ccy) >= rentBefore, "no fill lowers the rent index");
}
