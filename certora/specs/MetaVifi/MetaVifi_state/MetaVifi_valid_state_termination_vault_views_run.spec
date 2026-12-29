// Entry file for five termination invariants, the vault's views free, the set-once setters out. Own file: the twin.

import "MetaVifi_valid_state.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";
// TRUSTED: conf cuts setFactory, setKeeper, setVault from every property
import "../setup/core/MetaVifi_vault_views_nondet.spec";

// UNSAFE: conf cuts expansion, contraction from every property

// The setup binds the vault, factory and keeper, so each setter reverts on its first line, as the binders-once-set
// rules state; valid_state_termination.conf runs them on the same functions, views unmodelled.

use invariant terminatedHasLockedRate;
use invariant lockedRateImpliesTerminated;
use invariant terminatedHasNoParkedRedemption;
use invariant terminatedHasNoHub;
use invariant terminatedHasNoVaultFees;
