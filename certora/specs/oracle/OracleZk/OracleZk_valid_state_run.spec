// Entry file for OracleZk's invariants on its own scene, the gate it publishes to as a model. Own file: each run verifies one entry file.

import "OracleZk_valid_state.spec";
import "setup/OracleZk_solo.spec";

use invariant printWithARateCarriesItsSignedTime;
use invariant boundRequestCarriesAParametersHash;
use invariant boundRequestVerifierHasCode;
use invariant reentrancyGuardRestsNotEntered;
use invariant printNotStampedAfterNow;
use invariant unboundRequestCarriesNoParametersHash;
use invariant printEpochNotAfterTheVerifiersCurrentEpoch;
use invariant storedRequestSourceAgeWithinItsLimits;
