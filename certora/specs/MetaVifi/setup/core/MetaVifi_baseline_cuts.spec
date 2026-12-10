// The baseline scene's four door cuts, as methods entries; that scene's runners and category specs import this file.

// UNSAFE: the baseline's valid-state configurations exclude expansion and contraction; no invariant checked across them
methods {
    // UNSAFE: markYield, realizeForLoss and both termination doors leave the baseline scene
    function _MetaVifi.markYield() external returns (uint256) => NONDET DELETE;
    function _MetaVifi.realizeForLoss() external returns (uint256, uint256) => NONDET DELETE;
    function _MetaVifi.declareTermination(bytes32) external returns (uint256) => NONDET DELETE;
    function _MetaVifi.enforceTermination(bytes32) external returns (DataTypes.ThetaOutcome, uint256) => NONDET DELETE;
}
