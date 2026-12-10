// Entry file for the under-mark fee rule, depth floor bound; adds no rule, joins their setups. Own file: each run verifies one entry file.

import "VifiUSDC_unit_tests_no_fee_under_mark.spec";
import "../setup/pricing/VifiUSDC_depth_fee_floor_answers_definitions.spec";

// Runs the fee change's no fee under the mark rule on the fixed code with the fix's depth fee floor read bound to
// the core's own answer. It states its rule as written.

// The scene's neighbour models, bound at every setup (the rule's spec's, restated here).
override function setupVifiUSDCModels() {
    setupVifiUSDCNeighbours();
}

// The keeper's mark moves the core's marks, which the core model redraws (the rule's spec's, restated here).
override function onMarkVifiKeeperCVL(env e) {
    mvMarkYieldEffectCVL();
}

// NOTE: The rule as written, the depth fee floor read bound.
use rule utVuNoPerformanceFeeAtOrBelowTheMark;
