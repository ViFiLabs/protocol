// The solo vault's neighbours: the core, its keeper and the governance as CVL models.

import "../VifiUSDC_base.spec";
import "../../../../MetaVifi/setup/core/MetaVifi_cvl.spec";
import "../../../../shared/models/VifiKeeper_cvl.spec";
import "../../../../shared/models/VifiGovernance_cvl.spec";

// Two core views the vault reads that the core model leaves unanswered; a scene that gives the gate its own answer
// overrides vuCoreTerminationPendingCVL in its verify spec, since a second entry for one view is refused.
methods {
    // SAFE: one free answer per rule; no vault rule reads the gate twice across a call that could move it
    function _.terminationPending() external => vuCoreTerminationPendingCVL() expect bool UNRESOLVED;
    // SAFE: the core's pure view returns its compiled cap (MetaVifi.depthNavCapBps)
    function _.depthNavCapBps() external => vuCoreDepthNavCapBpsCVL() expect uint256 UNRESOLVED;
}

// Whether a live currency holds the core's termination gate shut.
persistent ghost bool ghostVuCoreTerminationPending;

// The core's termination gate (MetaVifi.terminationPending); the rules that the deposit and mint limits never
// revert rest on its answer never reverting.
// TRUSTED: the core's gate never reverts, as v4 holds each position's FT; it drops the gas of a long currency list
function vuCoreTerminationPendingCVL() returns bool {
    return ghostVuCoreTerminationPending;
}

// The core's depth NAV cap in basis points, DEPTH_NAV_CAP_BPS (MetaVifi.depthNavCapBps).
function vuCoreDepthNavCapBpsCVL() returns uint256 {
    return 10;
}

// Binds the models to the vault: the core it was built over, the core's USDC as its asset and the keeper the core
// names.
function setupVifiUSDCNeighbours() {
    address core = _VifiUSDC.metaVifiExt();
    require(core != _VifiUSDC,
        "TRUSTED: the deploy builds the vault over the core, a contract of its own (Deploy.vault)");
    setupMetaVifiCvl();
    setupMetaVifiCvlCustodian(core, _VifiUSDC, _VifiUSDC.asset());
    setupVifiKeeperModel(ghostMvCvlKeeper, core, _VifiUSDC);
    address governance = _VifiUSDC.governanceExt();
    require(governance != _VifiUSDC && governance != core && governance != ghostMvCvlKeeper,
        "TRUSTED: VifiGovernance is deployed apart from the vault, core and keeper (Deploy.vault)");
}
