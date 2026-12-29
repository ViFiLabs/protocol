// The one state between the two losses: the first raise closed one currency and its holder claimed. Two specs share it.

import "./MetaVifi_raise_slice_closing_order_point_answers.spec";
import "./MetaVifi_raise_slice_one_call_cuts.spec";

// One rule asserts these three lines of books at the end of its path; the other starts from the same three lines.

// The claim of the first currency's holders as the first raise closed it, USDC 6 dp.
definition MV_BETWEEN_LOSSES_CLAIM_FIRST() returns mathint = 131472403439;

// The closed currency: its holders are paid but for one raw unit of rounding, every other dollar book is empty.
definition MV_BETWEEN_LOSSES_FIRST(bool terminated, mathint lockedD, mathint sU, mathint hU, mathint qU, mathint bU,
    mathint sLossU, mathint bLossU) returns bool = terminated && lockedD == MV_CLOSING_POINT_RATE_FIRST()
    && sU == 1 && hU == 0 && qU == 0 && bU == 0 && sLossU == 0 && bLossU == 0;

// The live currency, untouched since the start.
definition MV_BETWEEN_LOSSES_SECOND(bool terminated, mathint sU, mathint hU, mathint qU, mathint bU, mathint sLossU,
    mathint bLossU, mathint rtSupply) returns bool = !terminated && sU == 112592740682 && hU == 0 && qU == 0 && bU == 0
    && sLossU == 0 && bLossU == 0 && rtSupply == 112592740681000000000001;

// The core: the first close's gain in the float, the claim paid out of idle USDC, no loss pending.
definition MV_BETWEEN_LOSSES_CORE(mathint aU, mathint aResU, mathint tU, mathint idle, mathint pendingSince,
    mathint venueValue, mathint venueMark) returns bool = aU == 1125543266 && aResU == 0 && tU == 0
    && idle == 40527596562 && pendingSince == 0 && venueValue == 72190687385 && venueMark == 73190687387;

// The state itself, as a starting state.
function setupMvBetweenLosses(env e) {
    bytes32 a = _MetaVifiRaise.currencyAt(0);
    bytes32 b = _MetaVifiRaise.currencyAt(1);
    require(_MetaVifiRaise.currencyCount(e) == 2, "UNSAFE: checked with two registered currencies");
    DataTypes.Currency ca = _MetaVifiRaise.currency(e, a);
    DataTypes.Currency cb = _MetaVifiRaise.currency(e, b);
    mvClosingPointKeys(a, b, ca.ft, ca.rt, cb.ft, cb.rt);
    require(MV_BETWEEN_LOSSES_FIRST(ca.terminated, ca.lockedD, ca.sU, ca.hU, ca.qU, ca.bU, ca.sLossU, ca.bLossU),
        "SCOPE: the first currency closed and its holder paid");
    require(MV_BETWEEN_LOSSES_SECOND(cb.terminated, cb.sU, cb.hU, cb.qU, cb.bU, cb.sLossU, cb.bLossU,
        ghostERC20TotalSupply256[cb.rt]), "SCOPE: the second currency live, its books as at the start");
    require(_MetaVifiRaise.adapterCount(e) == 1, "UNSAFE: checked with one listed venue");
    address venue = _MetaVifiRaise.adapters(e, 0);
    require(MV_BETWEEN_LOSSES_CORE(_MetaVifiRaise.aU(e), _MetaVifiRaise.aResU(e), _MetaVifiRaise.tU(e),
        ghostERC20Balances128[_MetaVifiRaise.usdc()][_MetaVifiRaise], _MetaVifiRaise.pendingLossSinceView(e),
        ghostWfVenueValue[venue], _MetaVifiRaise.aycMarked(e, venue)),
        "SCOPE: the float, the idle USDC and the venue after the first raise and the claim");
    require(ghostRaiseSliceCapacity[a] == 0 && ghostRaiseSliceCapacity[b] == 0,
        "SCOPE: the first loss spent what the pools could raise");
    ghostRaiseSliceClosedOf[a] = true;
    ghostRaiseSliceClosedOf[b] = false;
}
