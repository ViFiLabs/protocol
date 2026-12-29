// A hub push against the defend cap's share of it, from a wider start, its refusals' reads free. Own file: both.

import "MetaVifi_state_variable_transitions_issue_restatements.spec";
import "../setup/libmodels/MetaVifi_hub_push_refusal_reads_free.spec";

// The scene's start without the core's proved invariants, so every start of the rule as written is among these.
override function setupMetaVifiValidState(env e) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();
}

// NOTE: The rule as written, over more starts and more paths than its own scene, so a Verified here holds for it.
use rule hlMvAHubPushRaisesTheDefendAllowanceByAtMostTheCapsShare;
