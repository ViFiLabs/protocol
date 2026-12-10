// A Curator's defend from the hub charges nothing to the defend window. Own file: by topic only; it could join high_level.

import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";
import "../setup/core/MetaVifi_high_level_definitions.spec";

// MV-UT-82: a Curator's defend from the hub charges nothing to its currency's defend window.
rule utMvACuratorsDefendChargesNothingToTheWindow(env e, bytes32 id, uint256 d) {
    setupMetaVifiValidState(e);

    bool curator = ghostVifiGovernanceIsCurator[e.msg.sender];
    mathint spentBefore = ghostMvOneDefendSpentOf256;
    mathint windowBefore = ghostMvOneDefendWindowStartOf256;

    _MetaVifi.deployHubToHeadroom(e, id, d);

    assert(curator => ghostMvOneDefendSpentOf256 == spentBefore && ghostMvOneDefendWindowStartOf256 == windowBefore,
        "a Curator's defend leaves the window's spend and start as they were");
}
