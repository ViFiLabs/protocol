// Entry file for the escrow and rent rules with the cut part, on the baseline setup; adds no rule.

import "MetaVifi_variable_transitions_raise_cut.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
// TRUSTED: conf cuts setFactory, setKeeper, setVault from every property
import "../setup/core/MetaVifi_baseline_cuts.spec";

// UNSAFE: conf cuts expansion, contraction from every property

use rule vtMvClosedEscrowWithItsCutFallsOnlyByAFiatClaim;
use rule vtMvRentWithItsCutFallsOnlyByARentClaim;
use rule vtMvClosedEscrowWithItsCutFallsAtMostByTheBurnedValue;
