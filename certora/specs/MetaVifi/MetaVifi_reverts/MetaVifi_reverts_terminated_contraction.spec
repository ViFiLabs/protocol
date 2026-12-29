// A contraction is refused while the currency is terminated. Own file: no setup, the gate alone.

import "MetaVifi_reverts.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";

// --- reverts ---

// MV-RV-255: while the currency is terminated, no contraction returns, for any id it names.
// NOTE: No setup call: the scene binds each pinned id to the one currency's row and reads every other id as empty.
rule rvMvAContractionRefusedWhileTheCurrencyIsTerminated(env e, bytes32 id, int256 amount, address recipient,
    bytes data) {
    bool terminated = ghostMvOneCurrencyTerminated;

    _MetaVifi.contraction@withrevert(e, id, amount, recipient, data);
    bool reverted = lastReverted;

    assert(terminated => reverted, "no contraction returns while the currency is terminated");
}
