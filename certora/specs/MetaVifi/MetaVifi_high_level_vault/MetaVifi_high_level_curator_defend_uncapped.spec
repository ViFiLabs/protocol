// A Curator's defend can move more than the Allocator's cap. Own file: by topic only; it could join high_level.

import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";
import "../setup/core/MetaVifi_high_level_definitions.spec";

// MV-RC-46: a Curator's defend can move more than the Allocator's cap for its window.
rule rcMvACuratorsDefendCanPassTheAllocatorsCap(env e, bytes32 id, uint256 d) {
    setupMetaVifiValidState(e);

    bool curator = ghostVifiGovernanceIsCurator[e.msg.sender];
    mathint cap = (ghostMvOneCurrencySU256 + ghostMvOneCurrencyQU256 + ghostMvOneCurrencyBU256
        + ghostMvOneCurrencyHU256) * _MetaVifi.defendCapBps(e) / 10000;

    _MetaVifi.deployHubToHeadroom(e, id, d);

    satisfy(curator && to_mathint(d) > cap, "the hub moves past what an Allocator could spend");
}
