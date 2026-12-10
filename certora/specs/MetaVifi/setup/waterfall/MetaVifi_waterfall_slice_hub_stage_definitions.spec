// The alias and methods entries of the MetaVifi waterfall slice hub stage spec, which imports this file.

// Own scene over the real WaterfallLib.absorbStage, which the core's floors summarise; no core, no token, no venue.
// UNSAFE: optimistic loop_iter 3 drops a registry past three currencies.
using WaterfallLibAbsorbHarness as _WaterfallAbsorb;

methods {
    function _WaterfallAbsorb.absorbHubStage(uint256) external returns (uint256);
    function _WaterfallAbsorb.hubOf(bytes32) external returns (uint256) envfree;
    function _WaterfallAbsorb.vaultFeeOf(bytes32) external returns (uint256) envfree;
    function _WaterfallAbsorb.rentOf(bytes32) external returns (uint256) envfree;
    function _WaterfallAbsorb.escrowOf(bytes32) external returns (uint256) envfree;
    function _WaterfallAbsorb.isTerminated(bytes32) external returns (bool) envfree;
}
