// A floor set through setThetaMin lies in the core's band, and the theta clock reads theta against it at once. Own
// file: the harness with the band's top.

import "MetaVifi_LinkedssAMMHook_valid_state.spec";
import "setup/MetaVifi_LinkedssAMMHook_properties_definitions.spec";

methods {
    function _MetaVifi.thetaMinCeiling() external returns (uint256) envfree;
}

// --- unit_tests ---

// MS-UT-02: a floor governance sets lies in the core's band, and the theta clock then reads theta against it.
// NOTE: setThetaMin measures the clock at the old floor, writes the new one and measures again (MetaVifi.setThetaMin).
rule utMsASetFloorLiesInTheBandAndTheClockReadsIt(env e, uint256 thetaMin) {
    setupMetaVifiLinkedssAMMHookValidState(e);
    requireInvariant belowFloorImpliesOpenBreachWithTheRealHook(e);
    bytes32 id = ghostMvCurrencyIdOne;

    _MetaVifi.setThetaMin(e, id, thetaMin);

    assert(_MetaVifi.thetaMinFloor() <= thetaMin && thetaMin <= _MetaVifi.thetaMinCeiling(),
        "a floor governance sets lies in the core's band");
    assert(ghostMvOneThetaMinOf256 == thetaMin, "the currency's floor is the one set");
    assert(ghostMvOneThetaClockBelow <=> _MetaVifi.theta(id) < thetaMin,
        "the theta clock reads below exactly while theta is below the new floor");
}

// --- reachability ---

// MS-RC-26: governance can set a live currency's theta floor.
rule rcMsGovernanceCanSetAThetaFloor(env e, uint256 thetaMin) {
    setupMetaVifiLinkedssAMMHookValidState(e);
    requireInvariant belowFloorImpliesOpenBreachWithTheRealHook(e);
    bytes32 id = ghostMvCurrencyIdOne;
    mathint floorBefore = ghostMvOneThetaMinOf256;

    _MetaVifi.setThetaMin(e, id, thetaMin);

    satisfy(ghostMvOneThetaMinOf256 != floorBefore, "governance sets a new theta floor");
}
