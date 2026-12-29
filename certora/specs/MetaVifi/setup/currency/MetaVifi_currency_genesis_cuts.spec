// The genesis lane's five cuts, as methods entries; the lane's runners and high-level spec import this file.

methods {
    // UNSAFE: markYield, writeDown, realizeForLoss and both termination functions leave the genesis lane
    function _MetaVifi.markYield() external returns (uint256) => NONDET DELETE;
    function _MetaVifi.writeDown(address, uint256, bytes32) external => NONDET DELETE;
    function _MetaVifi.realizeForLoss() external returns (uint256, uint256) => NONDET DELETE;
    function _MetaVifi.declareTermination(bytes32) external returns (uint256) => NONDET DELETE;
    function _MetaVifi.enforceTermination(bytes32) external returns (DataTypes.ThetaOutcome, uint256) => NONDET DELETE;
}
