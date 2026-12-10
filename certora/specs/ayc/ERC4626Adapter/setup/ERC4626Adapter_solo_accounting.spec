// ERC4626Adapter over a vault that keeps its own share accounting, and its core as a model: the solo layer of the
// accounting confs only, in place of the shared venue model.

import "ERC4626Adapter_base.spec";
import "../../../shared/models/ERC4626VenueAccounting_cvl.spec";
import "../../../MetaVifi/setup/core/MetaVifi_cvl.spec";

methods {
    function _ERC4626Adapter.vault() external returns (address) envfree;
    function _ERC4626Adapter.usdc() external returns (address) envfree;
    function _ERC4626Adapter.metaVifi() external returns (address) envfree;
}

// Reached from setupERC4626Adapter through the override of setupERC4626AdapterModels in each accounting spec.
function setupERC4626AdapterAccountingNeighbours() {
    require(_ERC4626Adapter.usdc() != _ERC4626Adapter,
        "TRUSTED: the adapter is built over the deployment's USDC, a token other than the adapter itself");
    setupAccVenue(_ERC4626Adapter.vault(), _ERC4626Adapter, _ERC4626Adapter.usdc());
    setupMetaVifiCvl();
    require(ghostERC20Allowances256[_ERC4626Adapter.usdc()][_ERC4626Adapter][_ERC4626Adapter.vault()] == max_uint256,
        "TRUSTED: the ERC4626Adapter constructor sets the vault's unlimited USDC allowance once, never spent");
    require(_ERC4626Adapter.metaVifi() != _ERC4626Adapter && _ERC4626Adapter.metaVifi() != _ERC4626Adapter.usdc()
        && _ERC4626Adapter.metaVifi() != _ERC4626Adapter.vault(),
        "TRUSTED: the core, USDC and venue are contracts other than the adapter (Deploy.aycAdapter)");
}
