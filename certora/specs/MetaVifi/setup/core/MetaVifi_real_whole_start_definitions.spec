// What a real start holds beside its own figures, in one call for a rule whose start leaves it free.

import "MetaVifi_real_whole_start_no_factory_definitions.spec";
import "MetaVifi_real_unread_limits_definitions.spec";

// The start without the factory, then the factory's fee ceiling and the core's libraries off the precompiles.
function mvRealWholeStart(bool aVenueWasListed) {
    mvRealWholeStartNoFactory(aVenueWasListed);
    mvRealUnreadLimits();
    mvRealCoreOffPrecompiles();
}
