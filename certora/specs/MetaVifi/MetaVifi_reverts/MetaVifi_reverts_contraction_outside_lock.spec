// A contraction is refused outside an open lock. Own file: one rule apart from the shared family spec.

import "MetaVifi_reverts.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";

// MV-RV-62: a contraction is refused outside an open PoolManager lock.
// NOTE: Not decided as a whole; proved with the library call cut past the lock check, which refuses first.
rule rvMvContractionRefusesOutsideALock(env e, bytes32 id, int256 amount, address recipient, bytes data) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    bool outsideALock = mvOutsideALock();

    _MetaVifi.contraction@withrevert(e, id, amount, recipient, data);
    bool reverted = lastReverted;

    assert(outsideALock => reverted, "no fiat token is redeemed outside an open lock");
}
