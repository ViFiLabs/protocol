// One mark over the same three venues in two listing orders. Own file: its first rule is expected to fail.

import "../setup/waterfall/MetaVifi_waterfall_slice_mark_order_bad_debt_point_definitions.spec";

// --- high_level ---

// MV-HL-263b: from one real start, a mark lowers the same watermarks in either listing order.
// UNSAFE: two lending venues after one bad debt, sUSDS with nine days of unmarked interest; we lose other starts
rule hlMvAMarkAfterOneBadDebtLowersTheSameWatermarksInEitherListingOrder(env e, address a, address b, address c) {
    setupMvMarkOrderBadDebt(e, a, b, c);
    storage init = lastStorage;

    _MarkOrderPoint.markYield(e, MV_MARK_ORDER_FLOAT(), MV_MARK_ORDER_FEES());
    mathint aInOrder = _MarkOrderPoint.watermarkOf(a);
    mathint bInOrder = _MarkOrderPoint.watermarkOf(b);

    _MarkOrderPoint.swapFirstTwoVenues(e) at init;
    _MarkOrderPoint.markYield(e, MV_MARK_ORDER_FLOAT(), MV_MARK_ORDER_FEES());

    assert(_MarkOrderPoint.watermarkOf(a) == aInOrder && _MarkOrderPoint.watermarkOf(b) == bInOrder,
        "each venue keeps one watermark under either listing order");
}

// --- reachability ---

// MV-RC-308: a venue's watermark can depend on listing order while the booked loss does not.
// UNSAFE: two lending venues after one bad debt, sUSDS with nine days of unmarked interest; we lose other starts
rule rcMvAMarkCanMoveAWatermarkByTheListingOrderAlone(env e, address a, address b, address c) {
    setupMvMarkOrderBadDebt(e, a, b, c);
    storage init = lastStorage;

    uint256 floatInOrder;
    _, floatInOrder, _ = _MarkOrderPoint.markYield(e, MV_MARK_ORDER_FLOAT(), MV_MARK_ORDER_FEES());
    mathint aInOrder = _MarkOrderPoint.watermarkOf(a);
    mathint bInOrder = _MarkOrderPoint.watermarkOf(b);

    _MarkOrderPoint.swapFirstTwoVenues(e) at init;
    uint256 floatSwapped;
    _, floatSwapped, _ = _MarkOrderPoint.markYield(e, MV_MARK_ORDER_FLOAT(), MV_MARK_ORDER_FEES());

    satisfy(aInOrder == 296999999999 && bInOrder == 49036801804
        && _MarkOrderPoint.watermarkOf(a) == 297036801804 && _MarkOrderPoint.watermarkOf(b) == 48999999999
        && floatInOrder == 903536801800 && floatSwapped == floatInOrder,
        "36.801805 USDC of the loss moves from one venue to the other, the float falls alike");
}
