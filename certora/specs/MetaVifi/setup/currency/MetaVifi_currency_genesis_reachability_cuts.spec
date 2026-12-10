// The genesis lane's four cuts for its reachability rules, as methods entries, which its reachability spec imports.

methods {
    // UNSAFE: markYield, realizeForLoss, declareTermination and enforceTermination leave the scene (deferred)
    function _MetaVifi.markYield() external returns (uint256) => NONDET DELETE;
    function _MetaVifi.realizeForLoss() external returns (uint256, uint256) => NONDET DELETE;
    function _MetaVifi.declareTermination(bytes32) external returns (uint256) => NONDET DELETE;
    function _MetaVifi.enforceTermination(bytes32) external returns (DataTypes.ThetaOutcome, uint256) => NONDET DELETE;
}
