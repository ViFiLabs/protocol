// Entry file for the sweep after the close at one worked start. Own file: it pins that start's books and pools.

import "MetaVifi_variable_transitions_post_close_sweep.spec";
import "../setup/termination/MetaVifi_post_close_sweep_point_definitions.spec";

// The scene's setup word for word, then the one start, so a counterexample is a state the calls can reach.
// UNSAFE: one closed currency and one gift of fiat tokens to the stable pool's hook; no other start is checked
override function SETUP_MV(env e, env eFunc) {
    requireSameEnv(e, eFunc);
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();
    mvSweepPoint(e);
}

// NOTE: The rule as written, over the setup above.
use rule hlMvAPostCloseSweepLowersTheEscrowOfTheFtItParks;
