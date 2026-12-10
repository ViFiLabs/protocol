// Entry file for two theta clock bounds, the vault's views free, the set-once setters out. Own file: the twin.

import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";
import "../setup/core/MetaVifi_vault_views_nondet.spec";

// UNSAFE: conf cuts expansion, contraction from every property

// The setup binds the vault, factory and keeper, so each setter reverts on its first line, as the binders-once-set
// rules state; valid_state_theta.conf runs them on every function, views unmodelled.

// SCOPE: the conf's exclude_method leaves out setFactory, setKeeper and setVault
use invariant pausedTimeWithinTimeBelow;
use invariant breachTimeWithinTheRecordsAge;
