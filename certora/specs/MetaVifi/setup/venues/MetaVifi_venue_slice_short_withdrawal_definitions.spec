// The start of the example where the first venue's withdrawal answers no data, for the spec that imports this file.

import "MetaVifi_venue_slice_inside_a_sale_definitions.spec";

// The payout of the example, in raw USDC units: the 10,000 USDC idle and 90,000 out of the venues.
definition MV_SHORT_WITHDRAWAL_PAYOUT() returns uint256 = 100000000000;

// fund's floor for one ask at the first venue's caps, the higher of the two: two reads and two writes, with the 1/64
// reserve (AycLib._requireAsk).
hook GAS uint256 g {
    require(g >= 1970794, "SCOPE: the call holds fund's gas floor at every ask, so no refusal here comes from gas");
}

// The start: a sale has redeemed 100,200.400802 USDC and pays 100,000 of them. 10,000 USDC are idle, the two venues
// are worth the 260,000 and 180,000 they are marked at, and the second can pay the 90,000 the payout still needs.
function setupMvShortWithdrawalExample(env e) {
    setupMvInsideASale(e, 299199599198, 800400802);
    require(e.msg.value == 0, "SCOPE: fund is a library call of the core; its harness wrapper takes no ether");
    mvExampleFirstVenueIsWorth(260000000000);
    uint256 s = _AycVenueB.stateCount();
    require(!_AycVenueB.refusesWithdrawableAt(s) && _AycVenueB.withdrawableAt(s) == 180000000000
        && ghostERC20Balances128[_WaterfallMark.usdcToken()][_AycVenueB] == 180000000000,
        "SCOPE: the second venue reports its whole value as payable, and holds it");
    require(!_AycVenueB.refusesWithdrawAt(s) && !_AycVenueB.answersShortAt(e, s)
        && _AycVenueB.deliveredAt(s) == 90000000000 && _AycVenueB.consumedAt(s) == 90000000000,
        "SCOPE: the second venue pays the 90,000 USDC the payout asks of it and answers a whole word");
}

// The case: the first venue pays the whole pull, and its call succeeds with no return data, as this scene's stand-in
// (harnesses/AycVenueStandInShortWithdrawal.sol) can.
function mvFirstVenuePaysAndAnswersNothing(env e) {
    mvExampleFirstVenuePays(90000000000, 90000000000);
    require(_AycVenueA.answersShortAt(e, _AycVenueA.stateCount()),
        "SCOPE: the case, the first venue's withdrawal succeeds and returns no data");
}

// The case of the reach: the first venue reverts the same withdrawal.
function mvFirstVenueRefusesItsWithdrawal() {
    require(_AycVenueA.refusesWithdrawAt(_AycVenueA.stateCount()),
        "SCOPE: the case, the first venue reverts its withdrawal");
}
