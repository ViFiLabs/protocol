// Entry file for the whole mark's float bound and loss order, each venue's principal answered. Own file: the twin.

import "MetaVifi_waterfall_slice.spec";
import "../setup/waterfall/MetaVifi_waterfall_slice_principal.spec";

// The fixed mark reads a venue's principal() in the snapshot and the loss arm; unmodelled, both are AUTO havoc rows.
// Here one free answer per venue serves both unresolved reads, the slice's model; a read the stand-in resolves stays.
use rule hlMvTheMarkNeverRaisesTheFloat;
use rule hlMvTheMarkNeverWritesDownTheRentBook;
use rule hlMvTheMarkSpendsTheFloatBeforeAnyHub;
