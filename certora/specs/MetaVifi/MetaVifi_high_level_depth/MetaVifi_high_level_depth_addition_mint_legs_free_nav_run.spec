// Entry file for a depth addition's two mint legs, the NAV free per call. Own file: its free nav.

import "../MetaVifi_high_level/MetaVifi_high_level.spec";
import "../setup/libmodels/WaterfallLib_navwad_free.spec";

// NOTE: The rule as written; only the NAV changes. addDepth reads the NAV only for its NAV-movement check, so a free
// NAV only adds paths, and a Verified here holds for the code.
use rule hlMvDepthAdditionMintsAtTheOracleRateAndFundingRate;
