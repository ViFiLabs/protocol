// Entry file for SusdsAdapter's invariants, PSM3, its rate provider and core as models. Own file: each run verifies one entry file.

import "SusdsAdapter_valid_state.spec";
import "setup/SusdsAdapter_solo.spec";
import "setup/SusdsAdapter_valid_state_run_definitions.spec";

// The pins on this scene's models; an override binds only in the spec a conf verifies.
override function setupSusdsAdapterModels() {
    setupSusdsAdapterNeighbours();
}

use invariant premiumBoundIsAtMostTheMaximum;
use invariant adapterCoreIsNonzero;

// AY-VS-02a: the adapter's PSM3 reports the adapter's USDC and sUSDS as its own tokens.
invariant psm3ReportsTheAdaptersTokens()
    ghostAyPsm3ReportedUsdc[_SusdsAdapter.psm()] == _SusdsAdapter.usdc()
        && ghostAyPsm3ReportedSusds[_SusdsAdapter.psm()] == _SusdsAdapter.susds()
filtered { f -> !EXCLUDED_FUNCTION_AY(f) }
