// SusdsAdapter with PSM3, its rate provider and its core as models; no other scene compiles this adapter.

import "SusdsAdapter_base.spec";
import "../../../shared/models/PSM3_cvl.spec";
import "../../../MetaVifi/setup/core/MetaVifi_cvl.spec";

methods {
    function _SusdsAdapter.usdc() external returns (address) envfree;
    function _SusdsAdapter.metaVifi() external returns (address) envfree;

    // SAFE: a never reverting getter of Sky's rate relay time, only passed on (SusdsAdapter.priceUpdatedAt), read once
    function _.getRho() external => NONDET UNRESOLVED;
}

// Reached from setupSusdsAdapter through the override of setupSusdsAdapterModels that every spec of this scene's
// confs carries.
function setupSusdsAdapterNeighbours() {
    require(_SusdsAdapter.usdc() != _SusdsAdapter,
        "TRUSTED: the adapter is built over the Base USDC constant, a token other than the adapter (Addresses.USDC)");
    setupPSM3(_SusdsAdapter.usdc());
    setupMetaVifiCvl();
    require(ghostERC20Allowances256[_SusdsAdapter.usdc()][_SusdsAdapter][PSM3_AY_CVL()] == max_uint256,
        "TRUSTED: the SusdsAdapter constructor sets PSM3's unlimited USDC allowance once, never spent");
    require(ghostERC20Allowances256[SUSDS_AY_CVL()][_SusdsAdapter][PSM3_AY_CVL()] == max_uint256,
        "TRUSTED: the SusdsAdapter constructor sets PSM3's unlimited sUSDS allowance once, never spent");
    require(SUSDS_AY_CVL() != _SusdsAdapter && PSM3_AY_CVL() != _SusdsAdapter,
        "SCOPE: the adapter is a fresh deployment, neither the sUSDS token nor PSM3 at their Base addresses");
    require(_SusdsAdapter.metaVifi() != _SusdsAdapter && _SusdsAdapter.metaVifi() != _SusdsAdapter.usdc()
        && _SusdsAdapter.metaVifi() != PSM3_AY_CVL() && _SusdsAdapter.metaVifi() != SUSDS_AY_CVL(),
        "TRUSTED: the core is none of the adapter, USDC, PSM3, sUSDS (SusdsAdapter constructor; script/README.md:534)");
    require(ghostPSM3Pocket != _SusdsAdapter,
        "TRUSTED: PSM3's owner names a pocket of its own, never this adapter (PSM3.setPocket)");
    require(ghostPSM3Pocket != _SusdsAdapter.metaVifi(),
        "TRUSTED: PSM3's owner names a pocket of its own, never the core (PSM3.setPocket)");
}
