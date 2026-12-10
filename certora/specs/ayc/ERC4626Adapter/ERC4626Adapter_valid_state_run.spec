// Entry file for ERC4626Adapter's invariants, its vault and core as models. Own file: each run verifies one entry file.

import "ERC4626Adapter_valid_state.spec";
import "setup/ERC4626Adapter_solo.spec";
import "setup/ERC4626Adapter_redeem_plain_model.spec";
import "setup/ERC4626Adapter_valid_state_run_definitions.spec";

// The pins on this scene's models; an override binds only in the spec a conf verifies.
override function setupERC4626AdapterModels() {
    setupERC4626AdapterNeighbours();
}

use invariant vaultAssetIsTheAdaptersUsdc;
use invariant adapterCoreAndUsdcAreNonzero;
