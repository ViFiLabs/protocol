// Three of the write-down's refusals with the raise as a stand-in. Own file: the full code passes the size limit.

import "MetaVifi_venues_issue_restatements.spec";
import "../setup/venues/MetaVifi_venues_write_down_raise_stand_in_definitions.spec";

// --- reverts ---

use rule rvMvAWriteDownRefusesAVenueOffTheList;
use rule rvMvAWriteDownRefusesAVenueNoMarkFoundSilent;
use rule rvMvAWriteDownRefusesBeforeTheFreezeWindowNearsItsEnd;
