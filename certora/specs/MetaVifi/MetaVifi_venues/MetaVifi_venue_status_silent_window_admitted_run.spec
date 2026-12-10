// Entry file for the silent venue's count rule, the stand-ins as a deployment lists them. Own file: those premises.

import "MetaVifi_venue_status_silent_window.spec";
import "../setup/venues/MetaVifi_venue_gas_caps_admitted_definitions.spec";
import "../setup/waterfall/MetaVifi_waterfall_slice_gain_rate_admitted_definitions.spec";

// A listed venue is a contract the deployment wires; a precompile (address 255 or below) is none, and a call into
// one runs the precompile, not the stand-in.
function requireMvStatusVenueOffPrecompiles(address v) {
    require(to_mathint(v) > 255, "TRUSTED: a listed venue is a contract, no precompile");
}

// The scene's setup word for word, then both stand-ins off the precompiles and, when the registry lists them, each
// one's read gas and price age as listAdapter admits them, so a counterexample starts where a deployment can.
override function setupMvVenueStatus(env e) {
    setupEnv(e);
    setupAycVenues(_AycStatus, _AycVenueA.token());
    requireMvStatusVenueOffPrecompiles(_AycVenueA);
    requireMvStatusVenueOffPrecompiles(_AycVenueB);
    if (mvVenueStatusListsTheTwoStandIns()) {
        requireMvVenueReadGasAsListed(_AycVenueA);
        requireMvVenueReadGasAsListed(_AycVenueB);
        requireWfRateVenueAgeAsListed(_AycVenueA);
        requireWfRateVenueAgeAsListed(_AycVenueB);
    }
}

// NOTE: The rule as written, over the setup above.
use rule utMvAVenueSilentPastItsFreezeWindowCountsBelowItsWatermark;
