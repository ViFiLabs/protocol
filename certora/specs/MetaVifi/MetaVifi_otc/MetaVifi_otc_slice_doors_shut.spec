// The desk checks that shut every fill. Own file: its harness adds the price views; the stale rate is the slice's own.

import "../../shared/math.spec";
import "../../shared/tokens/erc20.spec";
import "../../oracle/OracleGate/setup/OracleGate_cvl.spec";
import "../setup/otc/MetaVifi_otc_slice_definitions_fill_rate.spec";

methods {
    function _OtcSlice.pFwdOf(bytes32) external returns (uint256) envfree;
    function _OtcSlice.pRevOf(bytes32) external returns (uint256) envfree;
}

// Whether a method is one of the slice's two forward fills, which the desk's forward price gates.
definition OTC_FORWARD_FILL(method f) returns bool =
    f.selector == sig:tryForward(bytes32, uint256).selector
    || f.selector == sig:tryForwardExactOut(bytes32, uint256).selector;

// Whether the live street price is off the block's by more than the band OtcLib._quote allows.
definition OTC_PAST_THE_BAND(mathint sLive, mathint sBlock) returns bool =
    (sLive > sBlock ? sLive - sBlock : sBlock - sLive) * OTC_BPS() > sBlock * OTC_TAU_BPS();

// --- high_level ---

// MV-HL-294: a fill whose direction has no desk price fills nothing and moves no book.
// NOTE: The found runs' start is not real: FT sits at address 0x1, RT and the pool manager at 0x0.
// The desk's price is 0 in each, as the rule asks.
rule hlMvAFillAtADoorWithNoPriceFillsNothing(env e, method f, bytes32 ccy, uint256 amount)
filtered { f -> OTC_SLICE_FILL(f) } {
    require(OTC_FORWARD_FILL(f) ? _OtcSlice.pFwdOf(ccy) == 0 : _OtcSlice.pRevOf(ccy) == 0,
        "SCOPE: the fill's door price is zero, the door off");
    mathint zFBefore = _OtcSlice.zFOf(ccy);
    mathint hUBefore = _OtcSlice.hUOf(ccy);
    mathint qUBefore = _OtcSlice.qUOf(ccy);
    mathint bUBefore = _OtcSlice.bUOf(ccy);
    mathint rentBefore = _OtcSlice.rentPerShareOf(ccy);

    uint256 filled;
    uint256 out;
    filled, out = otcSliceFill(f, e, ccy, amount);

    assert(filled == 0 && out == 0, "a fill at a door with no price fills nothing");
    assert(_OtcSlice.zFOf(ccy) == zFBefore && _OtcSlice.hUOf(ccy) == hUBefore && _OtcSlice.qUOf(ccy) == qUBefore
        && _OtcSlice.bUOf(ccy) == bUBefore && _OtcSlice.rentPerShareOf(ccy) == rentBefore,
        "a fill at a door with no price moves no book");
}

// MV-HL-295: a newer print waiting at the gate stops every desk fill.
// NOTE: The found runs' start is not real: FT sits at 0x1, RT, the pool manager and the gate at 0x0. The desk's price
// is 0 in each, so no found run shows a priced desk stopped by a waiting print.
rule hlMvAFillOnAPendingPrintFillsNothing(env e, method f, bytes32 ccy, uint256 amount)
filtered { f -> OTC_SLICE_FILL(f) } {
    require(ghostOtcSlicePrintPending[_OtcSlice.rateSourceOf(ccy)][ccy],
        "SCOPE: a newer accepted print waits at the currency's gate");
    mathint zFBefore = _OtcSlice.zFOf(ccy);
    mathint hUBefore = _OtcSlice.hUOf(ccy);
    mathint qUBefore = _OtcSlice.qUOf(ccy);
    mathint bUBefore = _OtcSlice.bUOf(ccy);
    mathint rentBefore = _OtcSlice.rentPerShareOf(ccy);

    uint256 filled;
    uint256 out;
    filled, out = otcSliceFill(f, e, ccy, amount);

    assert(filled == 0 && out == 0, "on a pending print a fill fills nothing");
    assert(_OtcSlice.zFOf(ccy) == zFBefore && _OtcSlice.hUOf(ccy) == hUBefore && _OtcSlice.qUOf(ccy) == qUBefore
        && _OtcSlice.bUOf(ccy) == bUBefore && _OtcSlice.rentPerShareOf(ccy) == rentBefore,
        "on a pending print a fill moves no book");
}

// MV-HL-296: a live street price over 10 bps off the block's stops every desk fill.
// NOTE: The block's price is read after the call: the observer writes it first and the fill leaves it.
rule hlMvAFillWithTheLiveStreetPricePastTheBandFillsNothing(env e, method f, bytes32 ccy, uint256 amount)
filtered { f -> OTC_SLICE_FILL(f) } {
    mathint sLive = _OtcSlice.liveStreetPriceOf(ccy);
    mathint zFBefore = _OtcSlice.zFOf(ccy);
    mathint hUBefore = _OtcSlice.hUOf(ccy);
    mathint qUBefore = _OtcSlice.qUOf(ccy);
    mathint bUBefore = _OtcSlice.bUOf(ccy);
    mathint rentBefore = _OtcSlice.rentPerShareOf(ccy);

    uint256 filled;
    uint256 out;
    filled, out = otcSliceFill(f, e, ccy, amount);
    bool pastTheBand = OTC_PAST_THE_BAND(sLive, _OtcSlice.sBlockOf(ccy));

    assert(pastTheBand => filled == 0 && out == 0, "past the band a fill fills nothing");
    assert(pastTheBand => _OtcSlice.zFOf(ccy) == zFBefore && _OtcSlice.hUOf(ccy) == hUBefore
        && _OtcSlice.qUOf(ccy) == qUBefore && _OtcSlice.bUOf(ccy) == bUBefore
        && _OtcSlice.rentPerShareOf(ccy) == rentBefore,
        "past the band a fill moves no book");
}

// MV-HL-297: a live mint price above the live street price stops every desk fill.
rule hlMvAFillWithTheMintPriceOverTheLiveStreetPriceFillsNothing(env e, method f, bytes32 ccy, uint256 amount)
filtered { f -> OTC_SLICE_FILL(f) } {
    require(_OtcSlice.mintPriceOf(ccy) > _OtcSlice.liveStreetPriceOf(ccy),
        "SCOPE: the live mint price is above the live street price");
    mathint zFBefore = _OtcSlice.zFOf(ccy);
    mathint hUBefore = _OtcSlice.hUOf(ccy);
    mathint qUBefore = _OtcSlice.qUOf(ccy);
    mathint bUBefore = _OtcSlice.bUOf(ccy);
    mathint rentBefore = _OtcSlice.rentPerShareOf(ccy);

    uint256 filled;
    uint256 out;
    filled, out = otcSliceFill(f, e, ccy, amount);

    assert(filled == 0 && out == 0, "with the mint price over the live street price a fill fills nothing");
    assert(_OtcSlice.zFOf(ccy) == zFBefore && _OtcSlice.hUOf(ccy) == hUBefore && _OtcSlice.qUOf(ccy) == qUBefore
        && _OtcSlice.bUOf(ccy) == bUBefore && _OtcSlice.rentPerShareOf(ccy) == rentBefore,
        "with the mint price over the live street price a fill moves no book");
}

// --- reachability ---

// MV-RC-240: a desk fill can meet a live street price over 10 bps off the block's.
// NOTE: The premise of the past-the-band rule is read after the call; this shows it true on a call that returns.
rule rcMvAFillCanMeetTheLiveStreetPricePastTheBand(env e, method f, bytes32 ccy, uint256 amount)
filtered { f -> OTC_SLICE_FILL(f) } {
    mathint sLive = _OtcSlice.liveStreetPriceOf(ccy);

    uint256 filled;
    uint256 out;
    filled, out = otcSliceFill(f, e, ccy, amount);

    satisfy(OTC_PAST_THE_BAND(sLive, _OtcSlice.sBlockOf(ccy)), "a fill meets a live street price past the band");
}
