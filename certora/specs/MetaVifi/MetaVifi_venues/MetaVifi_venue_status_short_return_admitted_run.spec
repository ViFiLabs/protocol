// Entry file for the short value return rule, venues' gas and age as admitted. Own file: those premises.

import "MetaVifi_venue_status_short_return.spec";
import "../setup/venues/MetaVifi_venue_gas_caps_admitted_definitions.spec";
import "../setup/waterfall/MetaVifi_waterfall_slice_gain_rate_admitted_definitions.spec";

// The scene's setup word for word, then, when the registry lists the stand-in and the short-return venue, each one's
// read gas and price age as listAdapter admits them, so no counterexample starts from a cap or an age no call writes.
override function setupMvVenueStatus(env e) {
    setupEnv(e);
    setupAycVenues(_AycStatus, _AycVenueA.token());
    if (mvShortReturnListed()) {
        requireMvVenueReadGasAsListed(_AycVenueA);
        requireMvVenueReadGasAsListed(_AycVenueShort);
        requireWfRateVenueAgeAsListed(_AycVenueA);
        requireWfRateVenueAgeAsListed(_AycVenueShort);
    }
}

// NOTE: The rules as written, over the setup above.
use rule rvMvAShortValueReturnNeverRevertsStatus;
use rule rcMvAStatusCallCompletesOnAShortValueReturn;
