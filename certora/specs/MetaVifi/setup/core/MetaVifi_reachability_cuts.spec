// The baseline scene's five cuts for its reachability rules, as methods entries, which its reachability spec imports.

methods {
    // UNSAFE: markYield, writeDown, realizeForLoss and both termination doors leave the baseline scene (7a keeps)
    function _MetaVifi.markYield() external returns (uint256) => NONDET DELETE;
    function _MetaVifi.writeDown(address, uint256, bytes32) external => NONDET DELETE;
    function _MetaVifi.realizeForLoss() external returns (uint256, uint256) => NONDET DELETE;
    function _MetaVifi.declareTermination(bytes32) external returns (uint256) => NONDET DELETE;
    function _MetaVifi.enforceTermination(bytes32) external returns (DataTypes.ThetaOutcome, uint256) => NONDET DELETE;
}
