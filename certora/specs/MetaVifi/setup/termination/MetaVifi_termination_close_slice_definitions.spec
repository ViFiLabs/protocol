// The alias and methods entries of the MetaVifi termination close slice spec, which imports this file.

using TerminationCloseHarness as _Close;

methods {
    function _Close.escrowOf(bytes32) external returns (uint256) envfree;
    function _Close.hubOf(bytes32) external returns (uint256) envfree;
    function _Close.vaultFeeOf(bytes32) external returns (uint256) envfree;
}
