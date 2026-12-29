// Entry file for the float's bounds, each venue answering alike on every read in a rule. Own file: its venue answers.

import "../MetaVifi_high_level/MetaVifi_high_level.spec";
import "../setup/waterfall/MetaVifi_waterfall_slice_read_word.spec";

// NOTE: The rules as written; only the venue reads change. A rule and the core read the unbooked loss in one block, and
// none of these calls writes a venue, so on the chain every read gets the same answers.
use rule hlMvDeployableFloatStaysWithinTheUnreservedFloat;
use rule hlMvDrawCeilingStaysWithinTheFloat;
use rule hlMvLossOfTheWholeFloatZeroesTheDrawCeiling;
use rule hlMvAManagerFeeBooksWithinTheUnreservedFloat;
use rule hlMvAReservationTakesWithinTheUnreservedFloat;
use rule hlMvAHubPushMovesWithinTheDeployableFloat;
