// Entry file for the deployable float against the unreserved float, the NAV free per call. Own file: its free nav.

import "../MetaVifi_high_level/MetaVifi_high_level.spec";
import "../setup/libmodels/WaterfallLib_navwad_free.spec";
// One answer per venue in a rule: the rule reads the unbooked loss twice, by two views, and writes nothing between.
import "../setup/waterfall/MetaVifi_waterfall_slice_read_word.spec";

// NOTE: The rule as written; only the NAV and the venue reads change. The buffer floor (navL() / 100) only lowers the
// deployable float, so any NAV covers the code's, and a Verified here holds for the code.
use rule hlMvDeployableFloatStaysWithinTheUnreservedFloat;
