// The alias, methods entries and premises of the MetaVifi termination exercise slice spec, which imports this file.

using TerminationExerciseHarness as _Exercise;

methods {
    function _Exercise.escrowOf(bytes32) external returns (uint256) envfree;
    function _Exercise.hubOf(bytes32) external returns (uint256) envfree;
    function _Exercise.fiatTokenOf(bytes32) external returns (address) envfree;
    function _Exercise.redemptionTokenOf(bytes32) external returns (address) envfree;
}

// Both legs of the currency stand over this core, which alone burns them, and are two tokens, as the factory makes
// them.
function requireExerciseLegsOverThisCore(bytes32 id) {
    address ft = _Exercise.fiatTokenOf(id);
    address rt = _Exercise.redemptionTokenOf(id);
    setupSplitLeg(ft, _Exercise);
    setupSplitLeg(rt, _Exercise);
    require(ft != rt, "TRUSTED: ViFiFactory makes both legs fresh and apart");
}
