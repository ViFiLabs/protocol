// Entry file for MV-VT-08a on the baseline setup; adds no rule. Own file: the old run file stays as it is.

import "MetaVifi_variable_transitions_baseline_run.spec";
// TRUSTED: conf cuts setFactory, setKeeper, setVault from every property
import "MetaVifi_variable_transitions_venue_loss_restatements.spec";

// UNSAFE: conf cuts expansion, contraction from every property

use rule vtMvLiveFeeBookFallsOutsideTheMarkAtMostByTheVenueLossPastTheFloat;
