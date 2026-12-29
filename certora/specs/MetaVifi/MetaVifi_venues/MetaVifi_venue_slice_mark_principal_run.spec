// Entry file for the mark rule that turns on a venue's principal, that read answered by the venue. Own file: that read.

import "MetaVifi_venue_slice.spec";
import "../setup/venues/MetaVifi_venue_slice_mark_principal_dispatch.spec";

// NOTE: The rule as written; the venue answers the mark's principal read as it answers the rule's own.
use rule hlMvTheMarkWritesAnEmptySilentVenueDownToTheUnmetLoss;
