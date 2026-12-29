// The contraction door's zero amount refusal with its OTC, funding and clock legs answered free. Own file: that cut.

import "MetaVifi_reverts.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_cw3_swapcut2.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";

// NOTE: VARQLib runs as code, so its zero amount check is read before any cut leg runs. The cut answers only what
// follows a passed gate, so it is read for refusals and no other rule.
use rule rvMvContractionRefusesAZeroAmount;
