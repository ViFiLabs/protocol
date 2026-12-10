// Entry file for seventeen core invariants, the vault's views free, the set-once setters out. Own file: the twin.

import "MetaVifi_valid_state.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";
import "../setup/core/MetaVifi_vault_views_nondet.spec";

// UNSAFE: conf cuts expansion, contraction from every property

// The setup binds the vault, factory and keeper, so each setter reverts on its first line, as the binders-once-set
// rules state; the ledger, registry, ramp and retired confs run them on every function, views unmodelled.

// SCOPE: the confs' exclude_method leaves out setFactory, setKeeper and setVault
use invariant reservationWithinFloat;
use invariant liveHeadroomNonNegative;
use invariant redemptionSupplyIsPositionPlusParked;
use invariant redemptionHeldOnlyByCoreAndPool;
use invariant poolRedemptionIsPosition;
use invariant rampInitialCapPositive;
use invariant rampInitialCapWithinCompiledMaximum;
use invariant rampStepPositive;
use invariant rampStepWithinCompiledMaximum;
use invariant rampCeilingAtLeastInitialCap;
use invariant rampCeilingWithinCompiledMaximum;
use invariant rampWindowAtLeastOneDay;
use invariant listedCurrencyRegistered;
use invariant registeredCurrencyListed;
use invariant otcRetentionFloorWithinOne;
use invariant otcRedemptionFloorWithinOne;
use invariant retiredClockRecordsStayEmpty;
