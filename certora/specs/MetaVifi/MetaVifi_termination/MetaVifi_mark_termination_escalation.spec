// A yield mark that finds an unabsorbed loss can escalate into the raise. Own file: its own escalation cuts.

import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/termination/MetaVifi_mark_termination_solo.spec";
import "../setup/core/MetaVifi_cw3_bounded_mark.spec";
import "../setup/termination/MetaVifi_mark_termination_cuts.spec";
import "../setup/termination/MetaVifi_mark_termination_escalation_cuts.spec";
import "../setup/termination/MetaVifi_mark_unplaced_loss_point_definitions.spec";

// ==================== Definitions ====================

// The library's mark, answered as its own steps give it from this start.
override function libMarkYieldBoundedCVL(uint256 aU) returns (uint256, uint256, uint256, uint256) {
    uint256 y;
    uint256 newAU;
    uint256 shortfall;
    uint256 backing;
    y, newAU, shortfall, backing = mvUnplacedLossMarkAnswer(aU);
    return (y, newAU, shortfall, backing);
}

// ==================== Properties ====================

// MV-RC-16: a yield mark that finds a loss its books cannot absorb can start a raise.
// UNSAFE: the raise is only recorded, not run; the example shows that it starts
// UNSAFE: the example stops where the raise begins; we lose the raise's own steps and refusals there
rule rcMvAMarkWithAShortfallCanEscalateIntoTheRaise(env e) {
    setupMvMarkUnplacedLoss(e);
    require(!ghostMvRaiseEntered, "SCOPE: binds the raise flag to this call: it starts unset");

    _MetaVifi.markYield(e);

    satisfy(ghostMvRaiseEntered, "a mark with a loss past its ledgers escalates into the raise");
}
