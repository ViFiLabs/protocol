// Entry file for the VARQ hook's invariants over the core stub and the PoolManager model. Own file: each run verifies one entry file.

import "VARQHook_valid_state.spec";
import "setup/VARQHook_solo.spec";

// The pins on this scene's models; an override binds only in the spec a conf verifies.
override function setupVARQHookModels() {
    setupVARQHookNeighbours();
}

use invariant boundKeyChargesNoPoolFee;
use invariant boundKeyNamesThisHook;
use invariant boundKeyTradesUsdc;
