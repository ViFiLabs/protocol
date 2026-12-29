// Entry file for the closed escrow rule at a rent claim, one start after a loss cut the rent. Own file: that start.

import "MetaVifi_variable_transitions_raise_cut.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";
import "../setup/termination/MetaVifi_variable_transitions_raise_cut_rent_claim_point_definitions.spec";

// ==================== Definitions ====================

// The venues' value as the loss check reads it: zero, since the start lists none and the code sums the listed ones.
override function libWaterfallVenueValueCVL() returns uint256 {
    return 0;
}

// The scene's setup word for word, then the one start, so a counterexample is a state the calls can reach.
override function SETUP_MV(env e, env eFunc) {
    requireSameEnv(e, eFunc);
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();
    setupMvRentClaimAfterLossStart(e);
}

// ==================== Properties ====================

// NOTE: The rule as written, over the setup above; the rule's own run files take it from any start.
use rule vtMvClosedEscrowWithItsCutFallsOnlyByAFiatClaim;
