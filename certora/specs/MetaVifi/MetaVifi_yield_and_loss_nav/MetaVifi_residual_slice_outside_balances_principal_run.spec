// Entry file for the residual rules, each venue's principal read once. Own file: each run verifies one entry file.

import "MetaVifi_residual_slice_outside_balances.spec";
import "../setup/waterfall/MetaVifi_waterfall_slice_principal.spec";

// The residual slice with each venue's principal answered once per rule, the waterfall slice's model: the fixed
// backing read asks a stale or unreadable venue for it.

// Re-read on this scene: the backing comparison reads no balance held outside the core.
use rule utMvTheBackingComparisonReadsNoBalanceOutsideTheCore;
