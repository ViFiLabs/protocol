// The expansion door's refusals with its swap legs answered free past the gates. Own file: the swap-leg cut.

import "MetaVifi_reverts.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_cw3_swapcut3.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";

// NOTE: Every gate here refuses before the swap legs run: the four modifiers, then MintLib's zero amount check as
// code. The cut answers only what follows a passed gate, so it is read for refusals and no other rule.
use rule rvMvExpansionRefusesWhilePaused;
use rule rvMvExpansionRefusesATerminatedCurrency;
use rule rvMvExpansionRefusesOutsideALock;
use rule rvMvExpansionRefusesInsideACoreDoor;
use rule rvMvExpansionRefusesAZeroAmount;
