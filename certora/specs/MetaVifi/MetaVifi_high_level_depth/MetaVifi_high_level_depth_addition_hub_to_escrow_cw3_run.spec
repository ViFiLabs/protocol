// A depth addition's hub and escrow books with the pool push and NAV reads answered free. Own file: the cw3 cut.

import "../MetaVifi_high_level/MetaVifi_high_level.spec";
import "../setup/core/MetaVifi_cw3.spec";

// NOTE: The hub, escrow and fee books are written before the push, which writes none of them. A push answering no RT
// and the whole minted FT leaves the parked FT as it was, so the location and desk checks pass it: every real book
// effect has a modelled call, and an assert Verified here holds for the code's four books.
use rule hlMvDepthAdditionMovesItsAmountFromTheHubIntoTheEscrow;
