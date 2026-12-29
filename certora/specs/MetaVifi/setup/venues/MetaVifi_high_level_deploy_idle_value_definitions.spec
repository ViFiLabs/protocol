// The imports and setup of the MetaVifi deployIdle watermark spec, which imports this file: the scene of the core's
// other venue deposit rules, and a venue's value as its stand-in answers it.

import "../../MetaVifi_state/MetaVifi_valid_state.spec";
import "../core/MetaVifi_solo.spec";
import "../core/MetaVifi_baseline_cuts.spec";
import "../core/MetaVifi_high_level_definitions.spec";

// The value a venue answers at its current state, as the stand-in it dispatches onto reads it; zero for any other.
function mvVenueValueNowCVL(address venue) returns mathint {
    if (venue == _AycVenueA) {
        return _AycVenueA.valuationAt(_AycVenueA.stateCount());
    }
    if (venue == _AycVenueB) {
        return _AycVenueB.valuationAt(_AycVenueB.stateCount());
    }
    return 0;
}
