// The baseline scene's five door cuts, as methods entries; that scene's runners and category specs import this file.

// UNSAFE: the baseline's valid-state configurations exclude expansion and contraction; no invariant checked across them
methods {
    // UNSAFE: markYield, writeDown, realizeForLoss and both termination functions leave the baseline scene
    function _MetaVifi.markYield() external returns (uint256) => NONDET DELETE;
    function _MetaVifi.writeDown(address, uint256, bytes32) external => NONDET DELETE;
    function _MetaVifi.realizeForLoss() external returns (uint256, uint256) => NONDET DELETE;
    function _MetaVifi.declareTermination(bytes32) external returns (uint256) => NONDET DELETE;
    function _MetaVifi.enforceTermination(bytes32) external returns (DataTypes.ThetaOutcome, uint256) => NONDET DELETE;
}
