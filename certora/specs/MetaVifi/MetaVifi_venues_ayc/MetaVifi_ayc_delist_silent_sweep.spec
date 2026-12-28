// A delisting whose sweep fails with no revert data. Own file: its conf builds the stand-in with a bare sweep refusal.

import "../setup/core/MetaVifi_reverts_definitions.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";

methods {
    function AycVenueStandIn.refusesSweepAt(uint256) external returns (bool) envfree;
}

// MV-RV-256: a delisting reverts when the venue's sweep fails with no revert data.
// NOTE: The conf builds harnesses/sweep_bare/AycVenueStandIn.sol, whose refused sweep is a bare revert(): no data,
// as a call that ran out of gas returns.
rule rvMvADelistingRevertsWhenItsSweepFailsWithNoData(env e) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    // The delisting's reads move no state, so the sweep is asked at the state the venue starts from
    uint256 s = _AycVenueA.stateCount();
    // A zero principal skips the retirement, so the sweep is asked
    bool silentSweep = _AycVenueA.principalAt(s) == 0 && _AycVenueA.refusesSweepAt(s);

    _MetaVifi.delistAdapter@withrevert(e, _AycVenueA);

    assert(silentSweep => lastReverted, "no delisting stands past a sweep that failed with no data");
}
