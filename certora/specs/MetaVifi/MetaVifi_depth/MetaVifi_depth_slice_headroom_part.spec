// Depth removal, headroom half: never falls, rises one unit at most. Own file: the whole rule times out, each half runs alone.

import "MetaVifi_depth_slice_rate_and_headroom.spec";

// MV-HL-179c: a depth removal never lowers the headroom, and raises it by one unit at most.
rule hlMvRemoveDepthLeavesTheHeadroomAsItWasOrOneUnitHigher(env e, bytes32 id, uint256 rOut) {
    setupPoolManager(_AirlockDepthEscrow.poolManagerOf(e));
    address ft = _AirlockDepthEscrow.fiatTokenOf(id);
    address rt = _AirlockDepthEscrow.redemptionTokenOf(id);
    require(ft != rt,
        "TRUSTED: the factory makes both legs fresh, apart from each other (ViFiFactory.createCurrency)");
    mathint headroomBefore = mvDepthHeadroom(id);

    _AirlockDepthEscrow.removeDepth(e, id, rOut);

    mathint headroomAfter = mvDepthHeadroom(id);

    assert(headroomBefore <= headroomAfter && headroomAfter <= headroomBefore + 1,
        "a depth removal leaves the headroom as it was or one unit higher");
}
